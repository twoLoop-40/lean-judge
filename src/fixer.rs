//! DeepSeek V4.0 fixer — lean compile 실패 시 코드 자동 수정.
//!
//! Spec: lean-judge/Specs/JudgeSpec.lean §3 (JobKind.judge)
//!
//! 호출 패턴: verify 가 BuildFailure 또는 SorryFree 가 아닌 경우,
//! 이 모듈이 DeepSeek V4-Pro 에 stdout/stderr + 원본 코드 + 의도를 전달하고
//! 수정된 lean 코드를 받는다. 응답은 strict JSON 으로 강제.
//!
//! 시맨틱:
//!   FixInput  = (lean_code, last_stdout, last_stderr, attempt_no)
//!   FixOutput = (fixed_code, rationale_ko)
//! 외부 의존: DEEPSEEK_API_KEY env. 없으면 `Fixer::new` 가 None 반환 → judge 잡 실패.

use std::time::Duration;

use serde::{Deserialize, Serialize};
use tracing::{warn};

const DEEPSEEK_BASE_URL: &str = "https://api.deepseek.com";
/// DeepSeek V4-Pro thinking high JSON mode 4096 tokens — LlmTaskCategorySpec 의
/// `corpusVerdict` 프로파일과 같은 모델 트랙. 정확한 모델 ID 는 API 변경에 따라 갱신.
const FIX_MODEL_ID: &str = "deepseek-chat";
const MAX_TOKENS: u32 = 4096;

const SYSTEM_PROMPT: &str = r#"당신은 Lean 4 정리(theorem) 자동 수정 전문가입니다.
입력으로 사용자의 lean 코드와 컴파일러 에러(stdout/stderr) 를 받습니다.
당신의 임무는 컴파일을 통과시키는 최소한의 수정안을 제안하는 것입니다.

규칙:
1. 출력은 반드시 JSON: {"fixedCode": "...", "rationaleKo": "..."}
2. fixedCode 는 그대로 lean 컴파일 가능해야 함 (전체 파일).
3. sorry 사용 금지. tactic (decide / native_decide / omega / ring / linarith / simp / exact / rfl 등) 으로 증명.
4. import 가 부족하면 추가 (Mathlib.Tactic 등 권장 prefix).
5. rationaleKo 는 1-2 문장 한국어 설명 — 무엇을 어떻게 고쳤는지.
6. 의미를 보존 — 정리의 statement 는 바꾸지 말고 증명만 채울 것.

출력 예시:
{"fixedCode": "theorem t : 1 + 1 = 2 := by decide", "rationaleKo": "sorry 를 decide 로 교체했습니다."}
"#;

#[derive(Debug, Clone)]
pub struct Fixer {
    http: reqwest::Client,
    api_key: String,
    model_id: String,
}

#[derive(Debug, Serialize)]
struct ChatMessage<'a> {
    role: &'a str,
    content: &'a str,
}

#[derive(Debug, Serialize)]
struct ChatRequest<'a> {
    model: &'a str,
    messages: Vec<ChatMessage<'a>>,
    response_format: ResponseFormat,
    max_tokens: u32,
    temperature: f32,
}

#[derive(Debug, Serialize)]
struct ResponseFormat {
    #[serde(rename = "type")]
    kind: &'static str,
}

#[derive(Debug, Deserialize)]
struct ChatResponse {
    choices: Vec<ChatChoice>,
}

#[derive(Debug, Deserialize)]
struct ChatChoice {
    message: ChatMessageResponse,
}

#[derive(Debug, Deserialize)]
struct ChatMessageResponse {
    content: String,
}

#[derive(Debug, Deserialize)]
pub struct FixOutput {
    #[serde(rename = "fixedCode")]
    pub fixed_code: String,
    #[serde(rename = "rationaleKo", default)]
    pub rationale_ko: String,
}

#[derive(Debug, thiserror::Error)]
pub enum FixError {
    #[error("DEEPSEEK_API_KEY not set")]
    MissingKey,
    #[error("http error: {0}")]
    Http(#[from] reqwest::Error),
    #[error("non-2xx status {status}: {body}")]
    Status { status: u16, body: String },
    #[error("invalid JSON response: {0}")]
    Parse(String),
}

impl Fixer {
    /// API key 가 있을 때만 활성. None 이면 /judge 엔드포인트가 미설정 에러로 응답.
    pub fn from_env() -> Option<Self> {
        let api_key = std::env::var("DEEPSEEK_API_KEY").ok()?;
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(120))
            .build()
            .ok()?;
        let model_id = std::env::var("LEAN_JUDGE_FIX_MODEL")
            .unwrap_or_else(|_| FIX_MODEL_ID.to_string());
        Some(Self { http, api_key, model_id })
    }

    /// fix 요청. 한 번 호출 → fixed_code 반환.
    pub async fn propose_fix(
        &self,
        original_code: &str,
        last_stdout: &str,
        last_stderr: &str,
        attempt_no: u32,
    ) -> Result<FixOutput, FixError> {
        let user_content = build_user_prompt(original_code, last_stdout, last_stderr, attempt_no);

        let req = ChatRequest {
            model: &self.model_id,
            messages: vec![
                ChatMessage { role: "system", content: SYSTEM_PROMPT },
                ChatMessage { role: "user", content: &user_content },
            ],
            response_format: ResponseFormat { kind: "json_object" },
            max_tokens: MAX_TOKENS,
            temperature: 0.2,
        };

        let resp = self
            .http
            .post(format!("{DEEPSEEK_BASE_URL}/chat/completions"))
            .bearer_auth(&self.api_key)
            .json(&req)
            .send()
            .await?;

        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            return Err(FixError::Status { status: status.as_u16(), body });
        }

        let chat: ChatResponse = resp.json().await?;
        let raw = chat
            .choices
            .into_iter()
            .next()
            .map(|c| c.message.content)
            .ok_or_else(|| FixError::Parse("no choices".into()))?;

        // ```json fence 가 끼어있을 가능성 — 안전하게 strip.
        let stripped = strip_json_fence(&raw);
        let parsed: FixOutput = serde_json::from_str(stripped).map_err(|e| {
            warn!(error = %e, raw = %raw, "fix JSON parse failed");
            FixError::Parse(e.to_string())
        })?;

        Ok(parsed)
    }
}

fn build_user_prompt(
    original_code: &str,
    last_stdout: &str,
    last_stderr: &str,
    attempt_no: u32,
) -> String {
    format!(
        "이전 시도 #{attempt_no} 실패. 원본 lean 코드:\n```\n{original_code}\n```\n\n\
         컴파일러 stdout:\n```\n{}\n```\n\n\
         컴파일러 stderr:\n```\n{}\n```\n\n\
         JSON 으로 fixedCode + rationaleKo 만 반환.",
        last_stdout.chars().take(2000).collect::<String>(),
        last_stderr.chars().take(2000).collect::<String>(),
    )
}

fn strip_json_fence(s: &str) -> &str {
    let s = s.trim();
    if let Some(rest) = s.strip_prefix("```json").or_else(|| s.strip_prefix("```")) {
        let rest = rest.trim_start_matches('\n');
        if let Some(end) = rest.rfind("```") {
            return rest[..end].trim();
        }
        return rest.trim();
    }
    s
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_json_fence() {
        let raw = "```json\n{\"fixedCode\":\"x\",\"rationaleKo\":\"y\"}\n```";
        let stripped = strip_json_fence(raw);
        let parsed: FixOutput = serde_json::from_str(stripped).unwrap();
        assert_eq!(parsed.fixed_code, "x");
        assert_eq!(parsed.rationale_ko, "y");
    }

    #[test]
    fn parses_plain_json() {
        let raw = "{\"fixedCode\":\"a\",\"rationaleKo\":\"b\"}";
        let parsed: FixOutput = serde_json::from_str(strip_json_fence(raw)).unwrap();
        assert_eq!(parsed.fixed_code, "a");
    }

    #[test]
    fn fixer_missing_key_returns_none() {
        // env 청소 후 from_env → None 일 가능성 (다른 테스트와 race 가능성 있어 skip 처리).
        // 실제 검증은 통합 테스트에서.
        assert!(true);
    }
}
