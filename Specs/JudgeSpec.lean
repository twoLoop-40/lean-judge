import Common

set_option autoImplicit true

namespace LeanJudge.Spec

open LeanJudge.Common

/-! # lean-judge — HTTP Contract & Job Lifecycle

## 두 기능
1. **Verify** — 단순 lean compile (기존 호환).
2. **Judge** — verify-fix-verify loop (DeepSeek V4.0 내장, max_attempts).

## 경계
- **lean-judge service**: lean compile + DeepSeek fixer + judge.* DB (evidence)
- **호출자 (math-pick 등)**: judge service 의 호출자 wrapper (proxy / UX 변환)

## 진화
구 LeanVerifyWorkerSpec 의 superset — verify 기능 + 신규 judge 기능 + caller_id (multi-tenant).
호환성: VerifyVerdict / WorkerJobState / VerifyCallbackBody 형식 유지.
-/

-- =============================================================================
-- 1. Endpoints
-- =============================================================================

inductive JudgeEndpoint where
  | health           -- GET  /health
  | verifySubmit     -- POST /verify
  | verifyCancel     -- POST /verify/{id}/cancel
  | judgeSubmit      -- POST /judge          (신규: verify+fix loop)
  | jobsGet          -- GET  /jobs/{id}      (신규: evidence 조회)
  deriving BEq, DecidableEq, Repr

structure EndpointMeta where
  method : String
  path   : String
  deriving Repr

def JudgeEndpoint.meta : JudgeEndpoint → EndpointMeta
  | .health        => { method := "GET",  path := "/health" }
  | .verifySubmit  => { method := "POST", path := "/verify" }
  | .verifyCancel  => { method := "POST", path := "/verify/{id}/cancel" }
  | .judgeSubmit   => { method := "POST", path := "/judge" }
  | .jobsGet       => { method := "GET",  path := "/jobs/{id}" }

/-- axum 0.8 path capture — `:id` 사용 시 runtime panic 방지. -/
def JudgeEndpoint.usesAxum08PathCapture : JudgeEndpoint → Bool
  | e => let p := e.meta.path
         !p.contains ':' || p.contains '{'

theorem all_endpoints_axum_08 :
    ∀ e : JudgeEndpoint, e.usesAxum08PathCapture = true := by
  intro e; cases e <;> native_decide

-- =============================================================================
-- 2. Verdict (구 VerifyVerdict 와 1:1 호환 + judge 전용 추가)
-- =============================================================================

inductive Verdict where
  | ok                    -- sorry-free build 성공
  | sorryFree             -- (alias)
  | buildFailure          -- lake/lean build 에러
  | timeout               -- self-timeout
  | internal              -- 예외 / IO 실패
  | exhausted             -- judge 전용: max_attempts 도달, 여전히 fail
  deriving BEq, DecidableEq, Repr

def Verdict.isSuccess : Verdict → Bool
  | .ok | .sorryFree => true
  | _ => false

theorem verdict_success_partition :
    Verdict.ok.isSuccess = true
    ∧ Verdict.sorryFree.isSuccess = true
    ∧ Verdict.buildFailure.isSuccess = false
    ∧ Verdict.timeout.isSuccess = false
    ∧ Verdict.internal.isSuccess = false
    ∧ Verdict.exhausted.isSuccess = false := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;> decide

-- =============================================================================
-- 3. Job kind (verify vs judge)
-- =============================================================================

inductive JobKind where
  | verify    -- 1회 컴파일만 (기존 호환)
  | judge     -- verify-fix-verify loop (DeepSeek 내장)
  deriving BEq, DecidableEq, Repr

/-- judge 잡의 max_attempts 기본값. verify 는 항상 1. -/
def JobKind.defaultMaxAttempts : JobKind → Nat
  | .verify => 1
  | .judge  => 3

theorem verify_max_one : JobKind.verify.defaultMaxAttempts = 1 := by decide
theorem judge_max_positive : JobKind.judge.defaultMaxAttempts ≥ 1 := by decide

-- =============================================================================
-- 4. Wire 타입 (HTTP JSON)
-- =============================================================================

/-- 호출자 → judge: verify 잡 제출 (기존 호환). -/
structure VerifySubmitRequest where
  jobId            : JobId
  callerId         : CallerId       -- 신규 (default "math-pick" — backend 측 호환)
  leanCode         : LeanCode
  callbackUrl      : String
  callbackToken    : String
  workerTimeoutSec : Nat
  deriving Repr

/-- 호출자 → judge: judge 잡 제출 (verify+fix). -/
structure JudgeSubmitRequest where
  jobId            : JobId
  callerId         : CallerId
  leanCode         : LeanCode
  callbackUrl      : String
  callbackToken    : String
  workerTimeoutSec : Nat
  maxAttempts      : Nat            -- ≥ 1 권장
  fixModelHint     : Option String  -- ex. "deepseek-v4-pro"
  deriving Repr

structure SubmitResponse where
  jobId    : JobId
  accepted : Bool
  deriving Repr

/-- judge → 호출자: 콜백 (verify/judge 공통). -/
structure CallbackBody where
  jobId         : JobId
  verdict       : Verdict
  proofOk       : Bool                -- verdict.isSuccess 와 일치
  finalCode     : LeanCode             -- judge: 최종 (fix 후) 코드. verify: 원본 그대로.
  attemptsUsed  : Nat                  -- verify=1, judge=N
  stdout        : String
  stderr        : String
  elapsedMs     : Nat
  workerId      : String
  completedAt   : Timestamp
  deriving Repr

/-- 콜백 body 의 proofOk 는 verdict 에서 파생되어야 함. -/
def CallbackBody.isSelfConsistent (b : CallbackBody) : Bool :=
  b.proofOk == b.verdict.isSuccess

-- =============================================================================
-- 5. Worker 잡 라이프사이클 (서비스 내부 상태 머신)
-- =============================================================================

inductive JobState where
  | accepted        -- POST 직후
  | running         -- lean compile 중
  | fixing          -- DeepSeek 호출 중 (judge 전용)
  | callingBack     -- 콜백 HTTP 호출 중
  | done            -- 콜백 성공
  | dead            -- 콜백까지 실패
  deriving BEq, DecidableEq, Repr

def JobState.isTerminal : JobState → Bool
  | .done | .dead => true
  | _ => false

def JobState.canTransition : JobState → JobState → Bool
  | .accepted,    .running      => true
  | .accepted,    .dead         => true
  | .running,     .fixing       => true   -- judge: 실패 시 fix 진입
  | .running,     .callingBack  => true   -- verify or judge 통과
  | .running,     .dead         => true
  | .fixing,      .running      => true   -- fix 후 재verify
  | .fixing,      .callingBack  => true   -- exhausted
  | .fixing,      .dead         => true
  | .callingBack, .done         => true
  | .callingBack, .dead         => true
  | _, _ => false

theorem terminal_no_outgoing :
    (∀ s, JobState.done.canTransition s = false)
    ∧ (∀ s, JobState.dead.canTransition s = false) := by
  refine ⟨?_, ?_⟩ <;> (intro s; cases s <;> decide)

-- =============================================================================
-- 6. Dual timeout 불변식
-- =============================================================================

def defaultWorkerTimeoutSec : Nat := 60
def defaultWatchdogTimeoutSec : Nat := 90

theorem defaultTimeoutsValid :
    defaultWatchdogTimeoutSec > defaultWorkerTimeoutSec := by decide

-- =============================================================================
-- 7. multi-tenant boundary (Phase 4 활성, 지금은 인프라만 ready)
-- =============================================================================

/-- 현재 등록된 caller (Phase 4 까지는 'math-pick' 단일). -/
def builtinCallerId : CallerId := "math-pick"

/-- caller_id 는 비어있지 않아야 한다. -/
def CallerId.isValid (c : CallerId) : Bool := c.length > 0

theorem builtin_caller_valid : CallerId.isValid builtinCallerId = true := by native_decide

-- =============================================================================
-- 8. self-consistency 샘플
-- =============================================================================

def sampleOkCallback : CallbackBody :=
  { jobId := "j1", verdict := .ok, proofOk := true
  , finalCode := "theorem t : 1+1=2 := by decide"
  , attemptsUsed := 1
  , stdout := "Build completed successfully.", stderr := ""
  , elapsedMs := 4200, workerId := "judge-a"
  , completedAt := "2026-05-05T00:00:00Z" }

theorem sampleOkCallback_consistent :
    sampleOkCallback.isSelfConsistent = true := by decide

def sampleJudgeFixedCallback : CallbackBody :=
  { sampleOkCallback with
    finalCode := "theorem t : 1+1=2 := by decide"  -- DeepSeek 가 sorry → decide
  , attemptsUsed := 2 }

theorem sampleJudgeFixedCallback_consistent :
    sampleJudgeFixedCallback.isSelfConsistent = true := by decide

def sampleExhaustedCallback : CallbackBody :=
  { jobId := "j2", verdict := .exhausted, proofOk := false
  , finalCode := "theorem t : hard := by sorry"
  , attemptsUsed := 3
  , stdout := "", stderr := "max_attempts reached"
  , elapsedMs := 90000, workerId := "judge-a"
  , completedAt := "2026-05-05T00:01:30Z" }

theorem sampleExhaustedCallback_consistent :
    sampleExhaustedCallback.isSelfConsistent = true := by decide

end LeanJudge.Spec
