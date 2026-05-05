import Common
import JudgeSpec

set_option autoImplicit true

namespace LeanJudge.Db

open LeanJudge.Common
open LeanJudge.Spec

/-! # JudgeDbSpec — judge.* schema mirror

`supabase/migrations/20260505000000_judge_schema_init.sql` 와 1:1 대응.
점진적 분리 단계 (지금: 같은 Supabase project / judge.* schema → 후속: 별도 project).

## 책임 분담
- `judge.*` schema 는 **lean-judge service 가 자체 service_role key 로 R/W**.
- math-pick backend 의 `lean_worker_logs` 와는 별도 채널 (운영 로그 vs evidence).
-/

-- =============================================================================
-- 1. Schema / table 이름
-- =============================================================================

def schemaName : String := "judge"

inductive JudgeTable where
  | callers
  | jobs
  | attempts
  deriving BEq, DecidableEq, Repr

def JudgeTable.name : JudgeTable → String
  | .callers  => "callers"
  | .jobs     => "jobs"
  | .attempts => "attempts"

def JudgeTable.fqn (t : JudgeTable) : String :=
  schemaName ++ "." ++ t.name

theorem fqn_callers : JudgeTable.callers.fqn = "judge.callers" := by native_decide
theorem fqn_jobs    : JudgeTable.jobs.fqn = "judge.jobs" := by native_decide
theorem fqn_attempts: JudgeTable.attempts.fqn = "judge.attempts" := by native_decide

-- =============================================================================
-- 2. callers — multi-tenant boundary
-- =============================================================================

structure CallerRow where
  callerId    : CallerId
  displayName : String
  apiKeyHash  : Option String   -- Phase 4 까지 NULL 허용 (stub)
  createdAt   : Timestamp
  deriving Repr

def builtinCaller : CallerRow :=
  { callerId := "math-pick"
  , displayName := "math-pick (built-in)"
  , apiKeyHash := none
  , createdAt := "2026-05-05T00:00:00Z" }

theorem builtin_caller_id_valid : CallerId.isValid builtinCaller.callerId = true := by
  native_decide

-- =============================================================================
-- 3. jobs — verify or judge 잡
-- =============================================================================

inductive VerdictWire where
  | pending
  | ok
  | sorryFree
  | buildFailure
  | timeout
  | internal
  | exhausted
  deriving BEq, DecidableEq, Repr

def VerdictWire.toString : VerdictWire → String
  | .pending      => "pending"
  | .ok           => "ok"
  | .sorryFree    => "sorry_free"
  | .buildFailure => "build_failure"
  | .timeout      => "timeout"
  | .internal     => "internal"
  | .exhausted    => "exhausted"

/-- SQL CHECK 의 enum 과 일치해야 함. 7 verdict 모두 등장. -/
def allVerdictWires : List VerdictWire :=
  [.pending, .ok, .sorryFree, .buildFailure, .timeout, .internal, .exhausted]

theorem verdict_wire_count : allVerdictWires.length = 7 := by decide

/-- JudgeSpec.Verdict (6 ctor) → VerdictWire (7 ctor: + pending).
    pending 은 잡 생성 시 초기 상태 — service 측 verdict 출현 전. -/
def verdictToWire : Verdict → VerdictWire
  | .ok           => .ok
  | .sorryFree    => .sorryFree
  | .buildFailure => .buildFailure
  | .timeout      => .timeout
  | .internal     => .internal
  | .exhausted    => .exhausted

theorem verdict_to_wire_total :
    ∀ v : Verdict, allVerdictWires.contains (verdictToWire v) = true := by
  intro v; cases v <;> decide

inductive JobKindWire where
  | verify
  | judge
  deriving BEq, DecidableEq, Repr

def JobKindWire.toString : JobKindWire → String
  | .verify => "verify"
  | .judge  => "judge"

def jobKindToWire : JobKind → JobKindWire
  | .verify => .verify
  | .judge  => .judge

structure JobRow where
  jobId         : JobId
  callerId      : CallerId
  callerJobId   : Option String
  kind          : JobKindWire
  initialInput  : LeanCode
  finalInput    : Option LeanCode
  verdict       : VerdictWire
  attemptsUsed  : Nat
  maxAttempts   : Nat
  callbackUrl   : Option String
  workerId      : Option String
  createdAt     : Timestamp
  finishedAt    : Option Timestamp
  deriving Repr

/-- 잡 행 자기정합: pending 이 아니면 finishedAt 이 채워져 있어야 함. -/
def JobRow.isConsistent (r : JobRow) : Bool :=
  match r.verdict with
  | .pending => r.finishedAt.isNone
  | _        => r.finishedAt.isSome

-- =============================================================================
-- 4. attempts — 시도별 evidence
-- =============================================================================

inductive AttemptKindWire where
  | verify
  | fix
  deriving BEq, DecidableEq, Repr

def AttemptKindWire.toString : AttemptKindWire → String
  | .verify => "verify"
  | .fix    => "fix"

structure AttemptRow where
  attemptId   : String       -- UUID
  jobId       : JobId
  attemptNo   : Nat
  kind        : AttemptKindWire
  input       : LeanCode
  verdict     : Option VerdictWire   -- fix 시 NULL
  stdout      : Option String
  stderr      : Option String
  llmModel    : Option String        -- fix 시 'deepseek-chat'
  llmPrompt   : Option String        -- fix 시 사용한 prompt
  rationaleKo : Option String        -- fix 시 한국어 설명
  elapsedMs   : Nat
  createdAt   : Timestamp
  deriving Repr

/-- attempts 자기정합: kind=verify 면 verdict 채워짐, kind=fix 면 llmModel 채워짐. -/
def AttemptRow.isConsistent (r : AttemptRow) : Bool :=
  match r.kind with
  | .verify => r.verdict.isSome
  | .fix    => r.llmModel.isSome

-- =============================================================================
-- 5. naturality — Spec ↔ SQL 1:1
-- =============================================================================

/-- 마이그레이션 파일 이름 (timestamp + 의미적 suffix). -/
def migrationFileName : String := "20260505000000_judge_schema_init.sql"

theorem migration_filename_format :
    migrationFileName.endsWith ".sql" = true
    ∧ migrationFileName.startsWith "20260505" = true := by
  refine ⟨?_, ?_⟩ <;> native_decide

/-- Spec 의 3 테이블이 SQL 파일에 모두 등장해야 한다는 의도 (런타임 검증). -/
def expectedTableCount : Nat := 3

theorem expected_tables :
    expectedTableCount = ([JudgeTable.callers, .jobs, .attempts]).length := by decide

/-- Phase 4 활성 시 caller_id NOT NULL + RLS policy 추가 — 그때까지 stub. -/
def phaseFourReady : Bool := false   -- 인프라는 ready, 활성화는 별도

theorem phase_four_pending : phaseFourReady = false := by decide

end LeanJudge.Db
