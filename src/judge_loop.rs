//! verify-fix-verify orchestrator.
//!
//! Spec: lean-judge/Specs/JudgeSpec.lean §3-§5 (JobKind.judge / JobState.fixing)
//!
//! 흐름:
//!   attempt #1: verify(original) → ok? → callback(ok, attemptsUsed=1) END
//!                                  → fail → fix(original, stdout, stderr) → fixed1
//!   attempt #2: verify(fixed1)   → ok? → callback(ok, attemptsUsed=2) END
//!                                  → fail → fix(fixed1, ...) → fixed2
//!   ...
//!   max_attempts 도달 → callback(exhausted, attemptsUsed=N)
//!
//! 모든 시도는 evidence (Vec<AttemptRecord>) 로 누적 → 외부 DB 저장은 호출자가.

use std::time::Duration;

use serde::Serialize;
use tracing::{info, warn};

use crate::fixer::{FixError, Fixer};
use crate::verifier::{run_lake_build, LakeOutcome, Verdict};

#[derive(Debug, Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct AttemptRecord {
    pub attempt_no: u32,
    pub kind: AttemptKind,        // verify or fix
    pub input_preview: String,    // 처음 200자
    pub verdict: Option<Verdict>,
    pub stdout_preview: String,
    pub stderr_preview: String,
    pub elapsed_ms: u64,
    pub llm_model: Option<String>,
    pub rationale_ko: Option<String>,
}

#[derive(Debug, Serialize, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum AttemptKind {
    Verify,
    Fix,
}

#[derive(Debug, Clone, Serialize)]
pub struct JudgeOutcome {
    pub final_code: String,
    pub final_verdict: Verdict,
    pub attempts_used: u32,
    pub exhausted: bool,
    pub attempts: Vec<AttemptRecord>,
}

/// verify-fix-verify 루프. fixer 가 None 이면 첫 verify 결과를 그대로 반환 (judge → verify 로 격하).
pub async fn run_judge_loop(
    initial_code: String,
    timeout: Duration,
    max_attempts: u32,
    fixer: Option<&Fixer>,
) -> JudgeOutcome {
    let max_attempts = max_attempts.max(1);
    let mut current_code = initial_code;
    let mut attempts: Vec<AttemptRecord> = Vec::new();
    let mut last_outcome: LakeOutcome = LakeOutcome {
        verdict: Verdict::Internal,
        stdout: String::new(),
        stderr: "no attempt".into(),
    };

    for attempt_no in 1..=max_attempts {
        // 1. verify
        let start = std::time::Instant::now();
        last_outcome = run_lake_build(current_code.clone(), timeout).await;
        let elapsed_ms = start.elapsed().as_millis() as u64;

        attempts.push(AttemptRecord {
            attempt_no,
            kind: AttemptKind::Verify,
            input_preview: preview(&current_code, 200),
            verdict: Some(last_outcome.verdict),
            stdout_preview: preview(&last_outcome.stdout, 500),
            stderr_preview: preview(&last_outcome.stderr, 500),
            elapsed_ms,
            llm_model: None,
            rationale_ko: None,
        });

        info!(
            attempt = attempt_no,
            verdict = ?last_outcome.verdict,
            elapsed_ms,
            "judge: verify done"
        );

        // 2. 성공이면 종료
        if matches!(last_outcome.verdict, Verdict::Ok | Verdict::SorryFree) {
            return JudgeOutcome {
                final_code: current_code,
                final_verdict: last_outcome.verdict,
                attempts_used: attempt_no,
                exhausted: false,
                attempts,
            };
        }

        // 3. 마지막 시도였으면 fix 시도 안 함
        if attempt_no >= max_attempts {
            break;
        }

        // 4. fixer 없으면 더 진행 못 함 (judge → verify 로 격하)
        let Some(fx) = fixer else {
            warn!("judge: fixer missing (DEEPSEEK_API_KEY?). aborting after first verify.");
            break;
        };

        // 5. fix 호출
        let fix_start = std::time::Instant::now();
        let fix_result = fx
            .propose_fix(&current_code, &last_outcome.stdout, &last_outcome.stderr, attempt_no)
            .await;
        let fix_elapsed_ms = fix_start.elapsed().as_millis() as u64;

        match fix_result {
            Ok(fix_out) => {
                attempts.push(AttemptRecord {
                    attempt_no,
                    kind: AttemptKind::Fix,
                    input_preview: preview(&current_code, 200),
                    verdict: None,
                    stdout_preview: preview(&fix_out.fixed_code, 500),
                    stderr_preview: String::new(),
                    elapsed_ms: fix_elapsed_ms,
                    llm_model: Some("deepseek-chat".into()),
                    rationale_ko: Some(fix_out.rationale_ko),
                });
                info!(attempt = attempt_no, fix_elapsed_ms, "judge: fix proposed");
                current_code = fix_out.fixed_code;
            }
            Err(FixError::MissingKey) => {
                warn!("judge: fixer missing key — aborting");
                break;
            }
            Err(e) => {
                attempts.push(AttemptRecord {
                    attempt_no,
                    kind: AttemptKind::Fix,
                    input_preview: preview(&current_code, 200),
                    verdict: None,
                    stdout_preview: String::new(),
                    stderr_preview: format!("fix error: {e}"),
                    elapsed_ms: fix_elapsed_ms,
                    llm_model: Some("deepseek-chat".into()),
                    rationale_ko: None,
                });
                warn!(attempt = attempt_no, error = %e, "judge: fix failed");
                break;
            }
        }
    }

    // exhausted — 마지막 verdict 가 BuildFailure/Timeout/Internal 이면 그대로
    JudgeOutcome {
        final_code: current_code,
        final_verdict: last_outcome.verdict,
        attempts_used: attempts.iter().filter(|a| a.kind == AttemptKind::Verify).count() as u32,
        exhausted: true,
        attempts,
    }
}

fn preview(s: &str, max: usize) -> String {
    s.chars().take(max).collect()
}
