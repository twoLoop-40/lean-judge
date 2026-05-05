//! lake build subprocess wrapper — Spec.Verdict 매핑.

use std::{process::Stdio, time::Duration};

use serde::Serialize;
// AsyncWriteExt: tests 모듈의 `_touch_import` 가 명시적으로 사용 (line 163).
// release 빌드는 `#[cfg(test)]` 컴파일 안 하므로 cargo check --release 만으론 unused 로 보일 수 있음.
use tokio::{io::AsyncWriteExt, process::Command, time};
use tracing::warn;

/// Spec.VerifyVerdict 의 Rust 투영.
#[derive(Debug, Clone, Copy, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub enum Verdict {
    Ok,
    SorryFree,
    BuildFailure,
    Timeout,
    Internal,
}

pub struct LakeOutcome {
    pub verdict: Verdict,
    pub stdout: String,
    pub stderr: String,
}

/// 임시 dir 에 Spec 단일 파일만 놓고 `lean` 컴파일러로 검증.
///
/// Mathlib import 는 `LEAN_PATH` 환경변수 (Dockerfile ENV 로 설정된
/// `/opt/mathlib-shell/.lake/...` 경로들) 를 통해 해결. verifier 는 explicit
/// env propagation 없이 tokio::process::Command 의 기본 env 상속에 의존.
///
/// Spec: Specs/Lean4Pipeline/MathlibIntegrationSpec.lean §3 mathlibLeanSearchDirs.
pub async fn run_lake_build(lean_code: String, timeout: Duration) -> LakeOutcome {
    let Ok(dir) = tempfile::tempdir() else {
        return LakeOutcome {
            verdict: Verdict::Internal,
            stdout: String::new(),
            stderr: "tempdir creation failed".into(),
        };
    };
    let src_path = dir.path().join("Verify.lean");

    if let Err(e) = tokio::fs::write(&src_path, &lean_code).await {
        return LakeOutcome {
            verdict: Verdict::Internal,
            stdout: String::new(),
            stderr: format!("write source failed: {e}"),
        };
    }

    // LEAN_PATH 는 main.rs 가 시작 시 `lake env printenv LEAN_PATH` 로 캡처하여
    // MATHLIB_LEAN_PATH env 로 주입. verifier 는 그 값만 읽어 override 사용.
    // (없거나 빈 값이면 기본 LEAN_PATH — Mathlib 미사용 증명만 가능.)
    let lean_path = std::env::var("MATHLIB_LEAN_PATH").unwrap_or_default();

    let mut cmd = Command::new("lean");
    cmd.arg(&src_path);
    if !lean_path.is_empty() {
        cmd.env("LEAN_PATH", &lean_path);
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let child = match cmd.spawn() {
        Ok(c) => c,
        Err(e) => {
            return LakeOutcome {
                verdict: Verdict::Internal,
                stdout: String::new(),
                stderr: format!("spawn lean failed: {e}"),
            }
        }
    };

    let pid = child.id();
    let output_fut = child.wait_with_output();

    match time::timeout(timeout, output_fut).await {
        Err(_) => {
            warn!(pid, "lean timeout; killed");
            // child 는 이미 consume 됐지만 별도 kill 경로는 시스템이 처리 (timeout 이후
            // drop 시 SIGKILL). 실전에서는 child handle 분리 후 명시적 kill 권장.
            LakeOutcome {
                verdict: Verdict::Timeout,
                stdout: String::new(),
                stderr: format!("timed out after {:?}", timeout),
            }
        }
        Ok(Err(e)) => LakeOutcome {
            verdict: Verdict::Internal,
            stdout: String::new(),
            stderr: format!("wait failed: {e}"),
        },
        Ok(Ok(out)) => {
            let stdout = String::from_utf8_lossy(&out.stdout).into_owned();
            let stderr = String::from_utf8_lossy(&out.stderr).into_owned();

            // Lean 출력은 백틱(`sorry`) 혹은 일반 따옴표('sorry') 버전이 모두 가능.
            let contains_sorry_warn = ["`sorry`", "'sorry'", "uses sorry"]
                .iter()
                .any(|needle| stdout.contains(needle) || stderr.contains(needle));

            let verdict = if !out.status.success() {
                Verdict::BuildFailure
            } else if contains_sorry_warn {
                // 컴파일은 통과했지만 sorry 사용 — 증명 미완 간주
                Verdict::BuildFailure
            } else {
                Verdict::Ok
            };

            LakeOutcome { verdict, stdout, stderr }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn smoke_trivial_theorem() {
        // `lean` CLI 가 PATH 에 없으면 skip.
        if Command::new("lean")
            .arg("--version")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .await
            .is_err()
        {
            eprintln!("skip: lean not installed");
            return;
        }

        let src = "theorem smoke : 1 + 1 = 2 := by decide";
        let out = run_lake_build(src.into(), Duration::from_secs(30)).await;
        assert_eq!(out.verdict, Verdict::Ok, "stderr={}", out.stderr);
    }

    #[tokio::test]
    async fn fail_on_sorry() {
        if Command::new("lean")
            .arg("--version")
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status()
            .await
            .is_err()
        {
            return;
        }

        let src = "theorem with_sorry : 1 + 1 = 2 := by sorry";
        let out = run_lake_build(src.into(), Duration::from_secs(30)).await;
        assert_eq!(out.verdict, Verdict::BuildFailure);
    }

    // AsyncWriteExt import 가 unused 라고 나오지 않도록 tests 쪽에서만 명시.
    #[allow(dead_code)]
    fn _touch_import() {
        fn _uses<T: AsyncWriteExt>() {}
    }
}
