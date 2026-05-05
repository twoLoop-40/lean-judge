//! lean-judge — Lean compile + AI 자동수정 service (Rust Axum).
//!
//! Spec: lean-judge/Specs/JudgeSpec.lean
//! 두 기능:
//!   1. **Verify** — 단순 lean compile (기존 호환).
//!      - POST /verify            : 새 잡 수락, accepted 즉시 반환
//!      - POST /verify/{id}/cancel: 잡 취소
//!   2. **Judge** — verify-fix-verify loop (DeepSeek V4.0 내장).
//!      - POST /judge             : verify → fail → DeepSeek fix → verify (max_attempts)
//!      - GET  /jobs/{id}         : evidence (attempts) 조회
//!
//! - GET  /health                : liveness
//!
//! 실제 lake build 는 tokio::spawn 으로 백그라운드에서 돌리고,
//! 완료 시 service 가 callbackUrl 로 POST 하여 결과 전달 (push-based).

mod fixer;
mod judge_loop;
mod verifier;

use std::{sync::Arc, time::Duration};

use axum::{
    extract::{Path, State},
    http::StatusCode,
    response::IntoResponse,
    routing::{get, post},
    Json, Router,
};
use dashmap::DashMap;
use serde::{Deserialize, Serialize};
use tower_http::{cors::CorsLayer, trace::TraceLayer};
use tracing::{error, info, warn};
use tracing_subscriber::EnvFilter;
use uuid::Uuid;

use fixer::Fixer;
use judge_loop::{run_judge_loop, JudgeOutcome};
use verifier::{LakeOutcome, Verdict};

/// callbackUrl 로부터 로그 endpoint URL 유도.
/// `/api/admin/lean-worker/callback` → `/api/admin/lean-worker/logs`
fn derive_log_url(callback_url: &str) -> String {
    callback_url.replacen("/callback", "/logs", 1)
}

/// best-effort 로그 push. 실패해도 무시 (워커 동작 방해 금지).
async fn push_log(
    http: &reqwest::Client,
    callback_url: &str,
    token: &str,
    worker_id: &str,
    level: &str,
    kind: &str,
    job_id: Option<&str>,
    message: impl Into<String>,
    payload: serde_json::Value,
) {
    let url = derive_log_url(callback_url);
    let body = serde_json::json!({
        "level": level,
        "kind": kind,
        "jobId": job_id,
        "workerId": worker_id,
        "message": message.into(),
        "payload": payload,
    });
    let _ = http
        .post(&url)
        .bearer_auth(token)
        .json(&body)
        .send()
        .await;
}

// ─── Types (Spec: VerifySubmitRequest / Response / CallbackBody) ────────────

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct VerifySubmitRequest {
    job_id: String,
    problem_id: String,
    lean_code: String,
    callback_url: String,
    callback_token: String,
    worker_timeout_sec: u64,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct VerifySubmitResponse {
    job_id: String,
    accepted: bool,
}

#[derive(Debug, Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct VerifyCallbackBody {
    job_id: String,
    verdict: Verdict,
    proof_ok: bool,
    stdout: String,
    stderr: String,
    elapsed_ms: u64,
    worker_id: String,
    completed_at: String,
}

// ─── State ──────────────────────────────────────────────────────────────────

#[derive(Clone)]
struct AppState {
    worker_id: String,
    inflight: Arc<DashMap<String, InflightJob>>,
    http: reqwest::Client,
    /// Spec: lean-judge/Specs/MathlibIntegrationSpec.lean §1 maxConcurrentVerifies=3.
    /// 동시 lean 프로세스 상한 — Mathlib import 가 프로세스당 ~1GB 쓰므로 메모리 보호.
    verify_gate: Arc<tokio::sync::Semaphore>,
    /// DeepSeek V4-Pro fixer. DEEPSEEK_API_KEY env 가 없으면 None → /judge 거부.
    fixer: Option<Fixer>,
    /// in-memory evidence (Phase 1: GET /jobs/{id} 용. Phase D 에서 judge.* DB 로 영속).
    evidence: Arc<DashMap<String, JudgeEvidence>>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct JudgeEvidence {
    job_id: String,
    caller_id: String,
    final_verdict: Verdict,
    attempts_used: u32,
    exhausted: bool,
    attempts: Vec<judge_loop::AttemptRecord>,
    completed_at: String,
}

#[derive(Clone)]
struct InflightJob {
    #[allow(dead_code)]
    cancel_tx: tokio::sync::watch::Sender<bool>,
}

// ─── Handlers ───────────────────────────────────────────────────────────────

async fn health() -> impl IntoResponse {
    Json(serde_json::json!({ "ok": true, "service": "lean-judge" }))
}

async fn submit(
    State(state): State<AppState>,
    Json(req): Json<VerifySubmitRequest>,
) -> impl IntoResponse {
    if req.job_id.is_empty() || req.lean_code.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(serde_json::json!({ "error": "job_id and lean_code required" })),
        )
            .into_response();
    }

    let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
    state
        .inflight
        .insert(req.job_id.clone(), InflightJob { cancel_tx });

    let job = req.clone();
    let s = state.clone();
    tokio::spawn(async move {
        run_and_callback(s, job, cancel_rx).await;
    });

    (
        StatusCode::ACCEPTED,
        Json(VerifySubmitResponse {
            job_id: req.job_id,
            accepted: true,
        }),
    )
        .into_response()
}

async fn cancel(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> impl IntoResponse {
    match state.inflight.get(&id) {
        Some(job) => {
            let _ = job.cancel_tx.send(true);
            (StatusCode::OK, Json(serde_json::json!({ "cancelled": true }))).into_response()
        }
        None => (
            StatusCode::NOT_FOUND,
            Json(serde_json::json!({ "error": "job not found" })),
        )
            .into_response(),
    }
}

// ─── Judge endpoint (verify+fix loop) ───────────────────────────────────────

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct JudgeSubmitRequest {
    job_id: String,
    #[serde(default = "default_caller_id")]
    caller_id: String,
    lean_code: String,
    callback_url: String,
    callback_token: String,
    worker_timeout_sec: u64,
    #[serde(default = "default_max_attempts")]
    max_attempts: u32,
}

fn default_caller_id() -> String { "math-pick".to_string() }
fn default_max_attempts() -> u32 { 3 }

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct JudgeSubmitResponse {
    job_id: String,
    accepted: bool,
    fixer_enabled: bool,
}

async fn judge_submit(
    State(state): State<AppState>,
    Json(req): Json<JudgeSubmitRequest>,
) -> impl IntoResponse {
    if req.job_id.is_empty() || req.lean_code.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(serde_json::json!({ "error": "jobId and leanCode required" })),
        )
            .into_response();
    }

    let fixer_enabled = state.fixer.is_some();
    if !fixer_enabled {
        warn!(job_id = %req.job_id, "judge submitted but DEEPSEEK_API_KEY missing");
        // Phase 1: 거부 대신 verify 로 격하 (max_attempts=1 효과). 명시적 503 도 가능 — 일단 격하.
    }

    let (cancel_tx, cancel_rx) = tokio::sync::watch::channel(false);
    state
        .inflight
        .insert(req.job_id.clone(), InflightJob { cancel_tx });

    let s = state.clone();
    let job = req.clone();
    tokio::spawn(async move {
        run_judge_and_callback(s, job, cancel_rx).await;
    });

    (
        StatusCode::ACCEPTED,
        Json(JudgeSubmitResponse {
            job_id: req.job_id,
            accepted: true,
            fixer_enabled,
        }),
    )
        .into_response()
}

async fn get_job_evidence(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> impl IntoResponse {
    match state.evidence.get(&id) {
        Some(e) => (StatusCode::OK, Json(serde_json::to_value(e.clone()).unwrap())).into_response(),
        None => (
            StatusCode::NOT_FOUND,
            Json(serde_json::json!({ "error": "job not found" })),
        )
            .into_response(),
    }
}

async fn run_judge_and_callback(
    state: AppState,
    req: JudgeSubmitRequest,
    mut cancel_rx: tokio::sync::watch::Receiver<bool>,
) {
    let start = std::time::Instant::now();
    let timeout = Duration::from_secs(req.worker_timeout_sec.max(5));

    let permit_fut = state.verify_gate.clone().acquire_owned();
    let _permit = tokio::select! {
        p = permit_fut => match p {
            Ok(p) => p,
            Err(_) => {
                warn!(job_id = %req.job_id, "semaphore closed");
                return;
            }
        },
        _ = cancel_rx.changed() => {
            warn!(job_id = %req.job_id, "cancelled while waiting for permit");
            state.inflight.remove(&req.job_id);
            return;
        }
    };

    info!(job_id = %req.job_id, max_attempts = req.max_attempts, "starting judge loop");

    let outcome: JudgeOutcome = tokio::select! {
        o = run_judge_loop(req.lean_code.clone(), timeout, req.max_attempts, state.fixer.as_ref()) => o,
        _ = cancel_rx.changed() => {
            warn!(job_id = %req.job_id, "cancelled mid-loop");
            JudgeOutcome {
                final_code: req.lean_code.clone(),
                final_verdict: Verdict::Internal,
                attempts_used: 0,
                exhausted: true,
                attempts: vec![],
            }
        }
    };

    let elapsed_ms = start.elapsed().as_millis() as u64;
    let proof_ok = matches!(outcome.final_verdict, Verdict::Ok | Verdict::SorryFree);

    // evidence in-memory 누적 (Phase D 에서 judge.* DB 로 영속).
    let completed_at = chrono::Utc::now().to_rfc3339();
    state.evidence.insert(
        req.job_id.clone(),
        JudgeEvidence {
            job_id: req.job_id.clone(),
            caller_id: req.caller_id.clone(),
            final_verdict: outcome.final_verdict,
            attempts_used: outcome.attempts_used,
            exhausted: outcome.exhausted,
            attempts: outcome.attempts.clone(),
            completed_at: completed_at.clone(),
        },
    );

    let body = serde_json::json!({
        "jobId": req.job_id.clone(),
        "verdict": outcome.final_verdict,
        "proofOk": proof_ok,
        "finalCode": outcome.final_code,
        "attemptsUsed": outcome.attempts_used,
        "exhausted": outcome.exhausted,
        "elapsedMs": elapsed_ms,
        "workerId": state.worker_id.clone(),
        "completedAt": completed_at,
        "kind": "judge",
    });

    // Push callback (retry x3, exp backoff)
    for attempt in 1..=3u32 {
        let res = state
            .http
            .post(&req.callback_url)
            .bearer_auth(&req.callback_token)
            .json(&body)
            .send()
            .await;
        match res {
            Ok(r) if r.status().is_success() => {
                info!(job_id = %req.job_id, "judge callback ok");
                break;
            }
            Ok(r) => warn!(job_id = %req.job_id, status = %r.status(), attempt, "judge callback non-2xx"),
            Err(e) => warn!(job_id = %req.job_id, error = %e, attempt, "judge callback error"),
        }
        tokio::time::sleep(Duration::from_secs(2u64.pow(attempt))).await;
        if attempt == 3 {
            error!(job_id = %req.job_id, "judge callback failed after retries");
        }
    }

    state.inflight.remove(&req.job_id);
}

// ─── Worker loop ────────────────────────────────────────────────────────────

async fn run_and_callback(
    state: AppState,
    req: VerifySubmitRequest,
    mut cancel_rx: tokio::sync::watch::Receiver<bool>,
) {
    let start = std::time::Instant::now();
    let timeout = Duration::from_secs(req.worker_timeout_sec.max(5));

    // Spec §1 maxConcurrentVerifies=3. permit 를 기다리는 동안에도 cancel 가능.
    let permit_fut = state.verify_gate.clone().acquire_owned();
    let _permit = tokio::select! {
        p = permit_fut => match p {
            Ok(p) => p,
            Err(_) => {
                warn!(job_id = %req.job_id, "semaphore closed");
                return;
            }
        },
        _ = cancel_rx.changed() => {
            warn!(job_id = %req.job_id, "cancelled while waiting for permit");
            state.inflight.remove(&req.job_id);
            return;
        }
    };

    info!(job_id = %req.job_id, "starting lean build (permit acquired)");

    let verify_future = verifier::run_lake_build(req.lean_code.clone(), timeout);

    let outcome: LakeOutcome = tokio::select! {
        o = verify_future => o,
        _ = cancel_rx.changed() => {
            warn!(job_id = %req.job_id, "cancelled");
            LakeOutcome {
                verdict: Verdict::Internal,
                stdout: String::new(),
                stderr: "cancelled".into(),
            }
        }
    };

    let elapsed_ms = start.elapsed().as_millis() as u64;
    let proof_ok = matches!(outcome.verdict, Verdict::Ok | Verdict::SorryFree);

    // 문제 상황 로그 push (best-effort).
    match outcome.verdict {
        Verdict::BuildFailure => {
            push_log(
                &state.http,
                &req.callback_url,
                &req.callback_token,
                &state.worker_id,
                "warn",
                "lake_build_failure",
                Some(&req.job_id),
                "lake build failure",
                serde_json::json!({
                    // Spec: LeanErrorExplainerSpec.previewCharLimit = 2000 (2026-04-23 상향).
                    "stdout_preview": outcome.stdout.chars().take(2000).collect::<String>(),
                    "stderr_preview": outcome.stderr.chars().take(2000).collect::<String>(),
                    "elapsed_ms": elapsed_ms,
                }),
            )
            .await;
        }
        Verdict::Timeout => {
            push_log(
                &state.http,
                &req.callback_url,
                &req.callback_token,
                &state.worker_id,
                "warn",
                "lake_build_failure",
                Some(&req.job_id),
                "lake build timeout",
                serde_json::json!({
                    "elapsed_ms": elapsed_ms,
                    "timeout_sec": req.worker_timeout_sec,
                }),
            )
            .await;
        }
        Verdict::Internal => {
            push_log(
                &state.http,
                &req.callback_url,
                &req.callback_token,
                &state.worker_id,
                "error",
                "worker_internal",
                Some(&req.job_id),
                "worker internal error",
                serde_json::json!({
                    "stderr": outcome.stderr.clone(),
                    "elapsed_ms": elapsed_ms,
                }),
            )
            .await;
        }
        Verdict::Ok | Verdict::SorryFree => {}
    }

    let body = VerifyCallbackBody {
        job_id: req.job_id.clone(),
        verdict: outcome.verdict,
        proof_ok,
        stdout: outcome.stdout,
        stderr: outcome.stderr,
        elapsed_ms,
        worker_id: state.worker_id.clone(),
        completed_at: chrono::Utc::now().to_rfc3339(),
    };

    // Push callback to backend (retry x3)
    for attempt in 1..=3u32 {
        let res = state
            .http
            .post(&req.callback_url)
            .bearer_auth(&req.callback_token)
            .json(&body)
            .send()
            .await;
        match res {
            Ok(r) if r.status().is_success() => {
                info!(job_id = %req.job_id, "callback ok");
                break;
            }
            Ok(r) => {
                warn!(
                    job_id = %req.job_id,
                    status = %r.status(),
                    attempt,
                    "callback non-2xx; retrying"
                );
            }
            Err(e) => {
                warn!(job_id = %req.job_id, error = %e, attempt, "callback error; retrying");
            }
        }
        tokio::time::sleep(Duration::from_secs(2u64.pow(attempt))).await;
        if attempt == 3 {
            error!(job_id = %req.job_id, "callback failed after retries");
            push_log(
                &state.http,
                &req.callback_url,
                &req.callback_token,
                &state.worker_id,
                "error",
                "callback_failure",
                Some(&req.job_id),
                "callback failed after 3 retries",
                serde_json::json!({
                    "callback_url": req.callback_url,
                    "verdict": format!("{:?}", body.verdict),
                    "elapsed_ms": body.elapsed_ms,
                }),
            )
            .await;
        }
    }

    state.inflight.remove(&req.job_id);
}

// ─── main ───────────────────────────────────────────────────────────────────

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    tracing_subscriber::fmt()
        .with_env_filter(EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .init();

    let worker_id = std::env::var("WORKER_ID").unwrap_or_else(|_| {
        format!("worker-{}", Uuid::new_v4().simple().to_string().split_at(8).0)
    });
    let port: u16 = std::env::var("PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(8001);

    // MATHLIB_PROJECT_ROOT 가 있으면 `lake env printenv LEAN_PATH` 를 한 번 돌려
    // 캐노니컬한 LEAN_PATH 를 추출한다. Dockerfile 에 하드코딩된 값보다 신뢰도 ↑ —
    // Mathlib 패키지 디렉토리 구조에 변화가 있어도 lake 가 항상 정확한 경로를 안다.
    let mathlib_root = std::env::var("MATHLIB_PROJECT_ROOT").unwrap_or_default();
    let mathlib_lean_path = if !mathlib_root.is_empty() {
        match std::process::Command::new("lake")
            .current_dir(&mathlib_root)
            .args(["env", "printenv", "LEAN_PATH"])
            .output()
        {
            Ok(o) if o.status.success() => {
                String::from_utf8(o.stdout).unwrap_or_default().trim().to_string()
            }
            Ok(o) => {
                warn!(stderr = %String::from_utf8_lossy(&o.stderr), "lake env printenv failed");
                String::new()
            }
            Err(e) => {
                warn!(error = %e, "lake binary missing?");
                String::new()
            }
        }
    } else {
        String::new()
    };
    // verifier.rs 가 이 값을 읽어 각 lean 호출에 LEAN_PATH 를 override 한다.
    unsafe { std::env::set_var("MATHLIB_LEAN_PATH", &mathlib_lean_path); }

    info!(
        %worker_id,
        port,
        %mathlib_root,
        mathlib_lean_path_len = mathlib_lean_path.len(),
        "starting lean-judge"
    );

    // Spec §1 maxConcurrentVerifies = 3.
    let verify_gate = Arc::new(tokio::sync::Semaphore::new(3));

    // DeepSeek fixer — env 있으면 활성, 없으면 /judge 가 503 반환.
    let fixer = Fixer::from_env();
    if fixer.is_some() {
        info!("DeepSeek V4 fixer enabled");
    } else {
        warn!("DEEPSEEK_API_KEY not set — /judge endpoint will fail. /verify still works.");
    }

    let state = AppState {
        worker_id,
        inflight: Arc::new(DashMap::new()),
        http: reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .build()?,
        verify_gate,
        fixer,
        evidence: Arc::new(DashMap::new()),
    };

    let app = Router::new()
        .route("/health", get(health))
        .route("/verify", post(submit))
        .route("/judge", post(judge_submit))
        .route("/jobs/{id}", get(get_job_evidence))
        .route("/verify/{id}/cancel", post(cancel))
        .with_state(state)
        .layer(CorsLayer::permissive())
        .layer(TraceLayer::new_for_http());

    let listener = tokio::net::TcpListener::bind(format!("0.0.0.0:{port}")).await?;
    info!("listening on 0.0.0.0:{port}");
    axum::serve(listener, app).await?;
    Ok(())
}
