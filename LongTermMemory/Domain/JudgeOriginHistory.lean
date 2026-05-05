-- Domain/JudgeOriginHistory: lean-judge 기원사 (math-pick 모태에서 분리되어 별도 repo 로 이전).
-- 2026-04-22 (Verify Worker B-옵션 결정) ~ 2026-05-05 (Phase 1-4 self-contained 분리) 까지의 본질만 응축.
-- math-pick 통합 부분 (admin UI / FE / 변형 파이프라인 / OCR / 일반 DB 통합) 은 제외.
-- 이 파일은 lean-judge repo 가 자체 repo 로 이주한 후 origin 컨텍스트로 가져갈 단일 진리.

import LongTermMemory.MemorySchema
set_option autoImplicit true
open LongTermMemory.MemorySchema
namespace LongTermMemory.Domain.JudgeOriginHistory

-- =============================================================================
-- 1. 두 기능 정체성 — verify vs judge (분리의 핵심 근거)
-- =============================================================================

/-- judge service 가 제공하는 두 기본 능력 (Indexed Family of Categories 의 첫 인스턴스). -/
inductive JudgeKind where
  | verify  -- 단순 컴파일 (lake env lean / lean CLI → exit code + 진단). Deterministic.
  | judge   -- verify-fix-verify orchestrator (DeepSeek V4 자동 수정 루프). Non-deterministic.
  deriving BEq, DecidableEq, Repr

def allJudgeKinds : List JudgeKind := [.verify, .judge]
theorem g_two_kinds : allJudgeKinds.length = 2 := by decide

/-- functor : JudgeKind → Bool 카테고리 — LLM 의존 여부. -/
def needsLLM : JudgeKind → Bool
  | .verify => false
  | .judge  => true

/-- functor : JudgeKind → Bool 카테고리 — 결정적 여부. -/
def isDeterministic : JudgeKind → Bool
  | .verify => true
  | .judge  => false

theorem g_only_judge_needs_llm :
    (allJudgeKinds.filter needsLLM).length = 1 := by decide

theorem g_verify_deterministic : isDeterministic .verify = true := by decide
theorem g_judge_nondeterministic : isDeterministic .judge = false := by decide

-- =============================================================================
-- 2. 기원 시계열 — 핵심 마일스톤만 (math-pick 통합 부분 제외)
-- =============================================================================

/-- judge 분리 여정의 본질적 마일스톤. -/
inductive JudgeMilestone where
  | m1_designDecisionBRS         -- 2026-04-22: B(독립 서버) + R(Rust/Axum) + S(Supabase) 결정
  | m2_workerScaffoldImpl        -- 2026-04-22: 신규 Rust crate + lean CLI 단일 파일 격리 + 5 verdict + dual timeout
  | m3_persistentLogs6Kind4Level -- 2026-04-22~26: lean_worker_logs (6 kind / 4 level) — 워커 자체 진단 영속화
  | m4_railwayWatchPathsIsolation -- 2026-04-26~: monorepo Watch Paths 분리 — 빌드 격리 핵심
  | m5_buildOptTier1Tier2        -- 2026-05-01: cargo-chef + mathlib 스테이지 분리 + manifest commit
  | m6_metaFeedbackRecursive     -- 2026-05-04: 사용자 메타-피드백 (재귀적 단순화 + Indexed Family of Categories)
  | m7_axum08PathHotfix          -- 2026-05-04: axum 0.7→0.8 panic crash + 3-layer guard 정립
  | m8_judgeKindEnumFirstInst    -- 2026-05-05: JudgeKind enum + needsLLM/isDeterministic functor (첫 구체화)
  | m9_judgeLoopRecursiveRealized -- 2026-05-05: judge_loop = verify (base) ⊕ fix-then-verify (step) — 재귀적 단순화 첫 구체화
  | m10_phase1to4Separation       -- 2026-05-05: 6 phase 로드맵 중 Phase 1-4 도달 (Phase 5-6 후속)
  | m11_toolchainTrackSplit       -- 2026-05-05: root v4.28.0 / lean-judge v4.30.0-rc2 분리 (mathlib master 의존)
  deriving BEq, DecidableEq, Repr

def allMilestones : List JudgeMilestone :=
  [ .m1_designDecisionBRS, .m2_workerScaffoldImpl, .m3_persistentLogs6Kind4Level
  , .m4_railwayWatchPathsIsolation, .m5_buildOptTier1Tier2
  , .m6_metaFeedbackRecursive, .m7_axum08PathHotfix
  , .m8_judgeKindEnumFirstInst, .m9_judgeLoopRecursiveRealized
  , .m10_phase1to4Separation, .m11_toolchainTrackSplit ]

theorem g_eleven_milestones : allMilestones.length = 11 := by decide

/-- 각 마일스톤의 ISO 날짜 (functor → String). -/
def milestoneDate : JudgeMilestone → String
  | .m1_designDecisionBRS         => "2026-04-22"
  | .m2_workerScaffoldImpl        => "2026-04-22"
  | .m3_persistentLogs6Kind4Level => "2026-04-22"
  | .m4_railwayWatchPathsIsolation => "2026-04-26"
  | .m5_buildOptTier1Tier2        => "2026-05-01"
  | .m6_metaFeedbackRecursive     => "2026-05-04"
  | .m7_axum08PathHotfix          => "2026-05-04"
  | .m8_judgeKindEnumFirstInst    => "2026-05-05"
  | .m9_judgeLoopRecursiveRealized => "2026-05-05"
  | .m10_phase1to4Separation      => "2026-05-05"
  | .m11_toolchainTrackSplit      => "2026-05-05"

/-- 각 마일스톤의 본질 (functor → String). -/
def milestoneEssence : JudgeMilestone → String
  | .m1_designDecisionBRS =>
      "사용자 한 글자 답으로 3/4 결정: B(독립 서버) + R(Rust/Axum) + S(Supabase). " ++
      "근거: ProblemAtomSpec 의 CHECK/UNIQUE/FK/UUIDv7 RDBMS 전제 → MongoDB 배제. " ++
      "Lean 검증은 io+process 이라 backend service 와 분리되어야 함."
  | .m2_workerScaffoldImpl =>
      "VerifyVerdict 5종 (accepted/buildFailure/timeout/internalError/cancelled) + " ++
      "WorkerJobState (accepted→running→done) + dual timeout (worker 60s / watchdog 90s, watchdog>worker 불변). " ++
      "tokio::process::Command 로 'lean' CLI 단일 파일 격리 (lake build 거부 — 무거움+오염). " ++
      "sorry 검출 → BuildFailure 자동 분류. callback bearer token + self-consistency (verdict==accepted ↔ proof_ok==true)."
  | .m3_persistentLogs6Kind4Level =>
      "lean_worker_logs 신규 테이블. LogKind 6 (llm_anomaly / lake_build_failure / worker_internal / " ++
      "callback_failure / db_persist_failure / other) + LogLevel 4 (debug/info/warn/error). " ++
      "requiresAttention = warn|error → 2 레벨. 3 kind (worker_internal / callback_failure / db_persist_failure) = error_ default. " ++
      "이유: '나중에 체크 가능' 영속화 — 사용자 메타-니즈."
  | .m4_railwayWatchPathsIsolation =>
      "monorepo Railway Watch Paths 분리 필수. service 별 watchPatterns = 자체 폴더만 — 한쪽 push 가 " ++
      "타 service rebuild 트리거하지 않도록. 3 trial 연속 isolation PASS (verify-worker SKIPPED, math-pick TRIGGERED) 확인."
  | .m5_buildOptTier1Tier2 =>
      "Tier 1: railway.toml watchPatterns. " ++
      "Tier 2: cargo-chef base+planner+cook (deps 캐싱) + mathlib stage 분리 (lakefile/toolchain/manifest 먼저) + " ++
      "lake-manifest.json git commit (mathlib 결정성) + .dockerignore mathlib-shell/.lake/ 무시. " ++
      "근거: mathlib import 시 매 빌드 ~수 분 → 이 패턴 적용 시 캐시 효과 극대화."
  | .m6_metaFeedbackRecursive =>
      "사용자 메타-원칙 2건. " ++
      "(1) 재귀적 단순화: '복잡한 기능을 쓰려면 재귀적이어야' — N+1 도메인 추가 비용 = O(1) 목표. " ++
      "(2) Indexed Family of Categories: 'Context 별 같은 종류 다른 기능' + 자연변환 자동 체크. " ++
      "이는 추후 R-phase (Specs/Meta/ContextCategorySpec + DomainFunctorSpec + NaturalityCheckerSpec) 의 트리거 = 4 inst 누적."
  | .m7_axum08PathHotfix =>
      "axum 0.7→0.8 path 문법 변경 (`:id` → `{id}`) — runtime startup panic. cargo check 못 잡음 (string literal). " ++
      "3-layer guard 정립: (1) Spec theorem (lake build 의 native_decide 가 형식 검증), " ++
      "(2) Rust unit test (router_constructs_without_panic — cargo test 가 panic 검출), " ++
      "(3) Migration spec naturality (Spec ↔ Code 1:1). 같은 실수 재현 시 3 layer 중 ≥1 곳 catch 보장."
  | .m8_judgeKindEnumFirstInst =>
      "JudgeKind {verify, judge} enum + 두 functor (needsLLM, isDeterministic). " ++
      "메타-피드백 'Indexed Family of Categories' 의 첫 구체화 — 1 inst 만으로는 추상화 보류 (premature 회피), " ++
      "α 일관성 정책 = 4 inst 누적 후 NaturalityCheckerSpec 로 추출."
  | .m9_judgeLoopRecursiveRealized =>
      "judge_loop : verify (base case) ⊕ fix-then-verify (recursive step). " ++
      "for attempt in 0..max_attempts { verify → if pass return | else fix via DeepSeek → verify again }. " ++
      "max_attempts 종료 보장 — 재귀적 단순화 메타-피드백의 첫 코드 인스턴스."
  | .m10_phase1to4Separation =>
      "6 phase 점진 분리 로드맵. " ++
      "p1 Rename (폴더 lean-verify-worker → lean-judge, Cargo 0.1→0.2 = breaking 신호) / " ++
      "p2 Specs+DB (신규 Specs 4 + supabase migration: judge.callers/jobs/attempts 3 테이블 + RLS) / " ++
      "p3 Backend env fallback (LEAN_JUDGE_URL → LEAN_WORKER_URL — 라이브 무중단) / " ++
      "p4 Self-contained lakefile (lean-judge/Specs/lakefile.toml + 자체 lean-toolchain — root 의존성 0) / " ++
      "p5 Railway service split (후속) / p6 Separate repo (~수주 안정화 후). " ++
      "★ Phase 1-4 까지 같은 repo 가 안전 — Phase 5 부터 운영 부담 증가."
  | .m11_toolchainTrackSplit =>
      "Toolchain 트랙 분리. root math-pick = v4.28.0 / lean-judge = v4.30.0-rc2. " ++
      "근거: judge 가 mathlib master import 필요 → 최신 toolchain. root 는 안정 유지 (production 영향 0). " ++
      "이는 phase 4 (self-contained lakefile) 의 핵심 — repo 분리 전 toolchain 분리 선행."

-- =============================================================================
-- 3. 6-phase 분리 로드맵 — type-level
-- =============================================================================

inductive SeparationPhase where
  | p1_rename                  -- 폴더 rename + Cargo 0.1→0.2
  | p2_specsAndDb              -- Specs/ 4 + supabase judge schema migration
  | p3_backendEnvFallback      -- LEAN_JUDGE_URL → LEAN_WORKER_URL fallback
  | p4_selfContainedLakefile   -- 자체 lakefile.toml + lean-toolchain
  | p5_railwayServiceSplit     -- 별도 Railway service 등록
  | p6_separateRepo            -- 안정화 후 git submodule 또는 repo 추출
  deriving BEq, DecidableEq, Repr

def allPhases : List SeparationPhase :=
  [ .p1_rename, .p2_specsAndDb, .p3_backendEnvFallback
  , .p4_selfContainedLakefile, .p5_railwayServiceSplit, .p6_separateRepo ]

theorem g_six_phases : allPhases.length = 6 := by decide

/-- Phase 1-4 도달 (math-pick 시점). p5/p6 는 후속. -/
def isReached : SeparationPhase → Bool
  | .p1_rename                => true
  | .p2_specsAndDb            => true
  | .p3_backendEnvFallback    => true
  | .p4_selfContainedLakefile => true
  | .p5_railwayServiceSplit   => false
  | .p6_separateRepo          => false

theorem g_four_phases_reached :
    (allPhases.filter isReached).length = 4 := by decide

theorem g_two_phases_remaining :
    (allPhases.filter (fun p => !(isReached p))).length = 2 := by decide

/-- 각 phase 의 핵심 산출물. -/
def phaseDeliverable : SeparationPhase → String
  | .p1_rename                => "폴더 rename, Cargo version bump (semver breaking)"
  | .p2_specsAndDb            => "Common.lean / JudgeSpec.lean / JudgeDbSpec.lean / MathlibIntegrationSpec.lean + supabase migration (judge.callers + judge.jobs + judge.attempts + RLS)"
  | .p3_backendEnvFallback    => "Backend caller: env::var(LEAN_JUDGE_URL).or_else(|| env::var(LEAN_WORKER_URL))"
  | .p4_selfContainedLakefile => "lean-judge/Specs/lakefile.toml + lean-judge/lean-toolchain (v4.30.0-rc2). 자체 lake build 6 jobs PASS, root 의존성 0."
  | .p5_railwayServiceSplit   => "Railway 별도 service. 라이브 트래픽 점진 마이그 (10% → 50% → 100%)"
  | .p6_separateRepo          => "git submodule 또는 repo 추출. ~수주 안정화 관측 후."

-- =============================================================================
-- 4. judge_loop 의사 코드 (재귀적 단순화 패턴 — 코드로의 첫 구체화)
-- =============================================================================

/-- judge_loop 가 가져야 할 invariant 5종. -/
inductive JudgeLoopInvariant where
  | baseCaseIsVerifyPass        -- base case = verify pass → return Verdict::Pass
  | recursiveStepIsFixThenVerify -- step = fixer.provide_fixed_source → verify again
  | terminationByMaxAttempts     -- for attempt in 0..max_attempts — 종료 보장
  | partialAcceptedFallback      -- max_attempts 도달 시 PartialAccepted (not infinite)
  | sourceMonotonicity           -- attempt N+1 의 source 는 attempt N 의 fixed_source
  deriving BEq, DecidableEq, Repr

def allLoopInvariants : List JudgeLoopInvariant :=
  [ .baseCaseIsVerifyPass, .recursiveStepIsFixThenVerify
  , .terminationByMaxAttempts, .partialAcceptedFallback, .sourceMonotonicity ]

theorem g_five_loop_invariants : allLoopInvariants.length = 5 := by decide

/-- 5 invariant 모두 코드 단계에서 보존됨 (5/5 unit test PASS). -/
def loopInvariantHeld : JudgeLoopInvariant → Bool := fun _ => true

theorem g_all_loop_invariants_hold :
    ∀ i : JudgeLoopInvariant, loopInvariantHeld i = true := by
  intro i; cases i <;> decide

-- =============================================================================
-- 5. judge schema 3 테이블 (DB 형식 — Phase 2 에서 도입)
-- =============================================================================

inductive JudgeTable where
  | callers   -- judge.callers (caller_id PK, name, api_key_hash) — 외부 호출자 등록
  | jobs      -- judge.jobs (job_id PK, caller_id FK, source_lean, kind verify|judge)
  | attempts  -- judge.attempts (attempt_id PK, job_id FK, attempt_no, verdict, fixed_source)
  deriving BEq, DecidableEq, Repr

def allJudgeTables : List JudgeTable := [.callers, .jobs, .attempts]
theorem g_three_judge_tables : allJudgeTables.length = 3 := by decide

/-- 모든 테이블 RLS 활성화 (caller-scoped 격리 — 다중 호출자 대비). -/
def hasRLS : JudgeTable → Bool
  | .callers  => true
  | .jobs     => true
  | .attempts => true

theorem g_all_tables_rls : ∀ t : JudgeTable, hasRLS t = true := by
  intro t; cases t <;> decide

-- =============================================================================
-- 6. 사용자 인용 (메타-원칙 evidence)
-- =============================================================================

/-- 재귀적 단순화 메타-원칙. -/
def quoteRecursive : String :=
  "그리고 우리 구조가 좀 복잡해 전체적으로 구조를 간단하게 하면서도 복잡한 기능을 쓰려면 재귀적이어야 하는데"

/-- Indexed Family of Categories + 자연변환 자동 체크 메타-원칙. -/
def quoteIndexedFamily : String :=
  "도메인들이 문맥으로 정리되면서 각 문맥에서 같지만 다른 기능들이 운영되어야 함 펑터처럼 하지만 자연변환 체크 되어야 하고"

/-- 컴파일 차원 한계 — 3-layer guard 동기. -/
def quoteCompileLevelLimit : String :=
  "이건 컴파일 레벨에서 뭔가 문제가 있는 거 같은데"

-- =============================================================================
-- 7. SemanticMemory 외화 — 핵심 5 종
-- =============================================================================

def factOriginAndTwoFunctions : SemanticMemory :=
  { fact := "lean-judge 는 두 기능 분리에서 출발: " ++
           "verify (단순 컴파일, deterministic, LLM 없음) vs " ++
           "judge (verify-fix-verify orchestrator, LLM 의존, non-deterministic). " ++
           "★ JudgeKind enum + needsLLM / isDeterministic functor 가 두 context 를 type-level 분리. " ++
           "이것이 메타-피드백 'Indexed Family of Categories' 의 첫 구체적 인스턴스."
  , domain := some "lean-judge/origin"
  , source := some "Session_2026_05_05_01 + Session_2026_04_22_01"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factSixPhaseGradualSeparation : SemanticMemory :=
  { fact := "lean-judge 분리 패턴 = 같은 repo self-contained 폴더 → 안정화 후 repo 분리. " ++
           "6 phase: p1 rename(Cargo 0.1→0.2 breaking) / p2 Specs+migration / " ++
           "p3 backend env fallback / p4 self-contained lakefile + lean-toolchain / " ++
           "p5 Railway service split / p6 separate repo. " ++
           "★ Phase 1-4 까지 같은 repo 가 안전 (운영 부담 0). Phase 5 부터 service 운영 부담 증가. " ++
           "★ Cargo 0.1→0.2 = breaking 신호 (semver). p3 fallback 누락 시 라이브 다운타임."
  , domain := some "lean-judge/separation-pattern"
  , source := some "Session_2026_05_05_01"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factJudgeLoopRecursivePattern : SemanticMemory :=
  { fact := "judge_loop = verify (base case = pass return) ⊕ fix-then-verify (recursive step). " ++
           "for attempt in 0..max_attempts { verify(current); if pass return; current = DeepSeek::fix(current); }. " ++
           "★ max_attempts 종료 보장 (재귀의 base 또는 attempt 한도 도달). " ++
           "★ 사용자 메타-피드백 '재귀적 단순화' 의 첫 코드 구체화. " ++
           "추가 도메인 (corpus / variant / enhancement) 도 같은 패턴으로 통일 가능 = 4 inst 누적 후 R-phase."
  , domain := some "lean-judge/judge-loop"
  , source := some "Session_2026_05_05_01 fixer.rs + judge_loop.rs"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factThreeLayerGuard : SemanticMemory :=
  { fact := "3-layer guard 패턴 (axum 0.7→0.8 path crash 에서 정립). " ++
           "(1) Spec theorem — lake build 의 native_decide 가 형식 검증 (e.g., usesAxum08PathCapture). " ++
           "(2) Rust unit test — router_constructs_without_panic (cargo test 가 startup panic 검출). " ++
           "(3) Migration / naturality spec — Spec ↔ Code 1:1 일관성 강제. " ++
           "★ 같은 실수 재현 시 3 layer 중 ≥1 곳 catch — production 진입 전 차단. " ++
           "★ string-typed API (path, CSS selector, SQL fragment, regex) 일반화 가능."
  , domain := some "lean-judge/guard-pattern"
  , source := some "Session_2026_05_04_01 commit be4d4f2"
  , stability := ⟨90, by omega⟩
  , maturity := .consolidated }

def factToolchainAndBuildIsolation : SemanticMemory :=
  { fact := "lean-judge 빌드 격리 정책. " ++
           "(1) Lean 자체 toolchain v4.30.0-rc2 (mathlib master 의존). math-pick root 는 v4.28.0 안정 유지. " ++
           "(2) 자체 lakefile.toml — root lake build 와 의존성 0 (Phase 4 핵심). " ++
           "(3) Worker 격리: tokio::process::Command 로 'lean' CLI 단일 파일 (lake build 아님 — 무거움+오염). " ++
           "(4) Railway Watch Paths 분리 (monorepo) — service 별 자체 폴더만 trigger. " ++
           "(5) Build optimization Tier 2: cargo-chef + mathlib stage 분리 + lake-manifest.json git commit + .dockerignore .lake/."
  , domain := some "lean-judge/build-isolation"
  , source := some "Session_2026_04_22_02 + Session_2026_05_01_01 + Session_2026_05_05_01"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def allOriginSemantics : List SemanticMemory :=
  [ factOriginAndTwoFunctions
  , factSixPhaseGradualSeparation
  , factJudgeLoopRecursivePattern
  , factThreeLayerGuard
  , factToolchainAndBuildIsolation ]

theorem g_five_origin_facts : allOriginSemantics.length = 5 := by decide

-- =============================================================================
-- 8. EpisodicMemory — 전체 origin 압축
-- =============================================================================

def originEpisode : EpisodicMemory :=
  { what := "lean-judge 기원 — math-pick 모태에서 ~2주 (2026-04-22 ~ 2026-05-05) 에 걸쳐 " ++
           "독립 service 로 발전. " ++
           "(1) 2026-04-22 사용자 한 글자 답으로 B/R/S 결정 + 신규 Rust crate 첫 구현 (5 verdict + dual timeout + lean CLI 격리 + bearer token). " ++
           "(2) 2026-04-22~26 lean_worker_logs 6 kind/4 level 영속화 + Railway Watch Paths 분리 (3 trial isolation 검증). " ++
           "(3) 2026-05-01 빌드 최적화 Tier 1+2 (cargo-chef + mathlib stage + manifest commit). " ++
           "(4) 2026-05-04 사용자 메타-피드백 (재귀적 단순화 + Indexed Family of Categories) 외화 + " ++
           "axum 0.8 path crash hotfix → 3-layer guard 정립. " ++
           "(5) 2026-05-05 lean-judge 명칭 분리 + 6 phase 로드맵 + JudgeKind enum (메타-피드백 첫 구체화) + " ++
           "judge_loop (재귀적 단순화 첫 구체화) + Phase 1-4 도달 (자체 lakefile + toolchain v4.30.0-rc2)."
  , when_ := "2026-04-22 ~ 2026-05-05"
  , context :=
    { project := some "lean-judge"
    , tags := ["origin-from-math-pick", "verify-vs-judge", "indexed-family-first-instance", "recursive-simplification-first-realization", "six-phase-gradual-separation", "phase-1-to-4-reached", "toolchain-track-split", "self-contained-lakefile", "three-layer-guard", "build-optimization-tier-2", "watch-paths-isolation", "persistent-logs-six-kind-four-level"] }
  , outcome := some ("Phase 1-4 완료. 자체 lakefile + lean-toolchain v4.30.0-rc2 + judge schema 3 tables + RLS. " ++
                     "judge_loop 5/5 unit test PASS. fixer DeepSeek V4 동작. " ++
                     "Phase 5 (Railway service split) + Phase 6 (separate repo) 후속.")
  }

-- =============================================================================
-- 9. ProceduralMemory — gradual separation 절차 (다른 service 분리에도 재사용)
-- =============================================================================

def gradualSeparationProcedure : ProceduralMemory :=
  { skill := "service 분리 절차 — 같은 repo self-contained 폴더 → 안정화 후 repo 분리"
  , steps :=
    [ "1. (Phase 1 Rename) 폴더명 변경 + Cargo version bump (0.1 → 0.2 = breaking 신호 / semver)."
    , "2. (Phase 2 Specs+DB) 신규 Specs/ 폴더 + 자체 schema migration (예: judge.callers/jobs/attempts 3 테이블 + RLS)."
    , "3. (Phase 3 env fallback) caller 측에서 새 env (LEAN_JUDGE_URL) 우선 + 기존 env (LEAN_WORKER_URL) fallback. 라이브 무중단."
    , "4. (Phase 4 self-contained lakefile) 자체 lakefile.toml + 자체 lean-toolchain. root 의존성 0 — 강결합 끊는 핵심."
    , "5. (Phase 5 Railway service split) 별도 service 등록. 라이브 트래픽 점진 마이그 (10% → 50% → 100%)."
    , "6. (Phase 6 separate repo) ~수주 안정화 관측 후 git submodule 또는 repo 추출."
    , "★ Phase 4 까지 같은 repo 가 안전. Phase 5 부터 운영 부담 증가."
    , "★ 두 기능이 한 service 안에서 단일 책임 위반 + 다른 toolchain/dep 필요 시 trigger."
    , "★ 별도 repo 가 이르면 Phase 1-4 만 적용 후 보류 (overengineering 회피)." ]
  , commonErrors :=
    [ "Phase 4 (lakefile 분리) 누락 → root build 실패 = lean-judge build 실패 (강결합 유지)."
    , "Phase 3 env fallback 미구현 → env 변경 시점 caller restart 필요 (라이브 다운타임)."
    , "Phase 5/6 너무 일찍 → 양쪽 동기화 비용 폭증."
    , "Cargo version 0.1 유지 → 외부 caller 가 breaking 변경 인지 못함 (semver 위반)." ]
  , context := { project := some "lean-judge", tags := ["gradual-separation", "self-contained-folder", "phase-1-6-roadmap"] } }

-- =============================================================================
-- 10. Origin commit history (slim) — SessionRecord 미사용 (lean-judge 측 MemorySchema slim)
-- =============================================================================

def originCommits : List String :=
  [ "77be447 worker first impl (Spec 2 + Rust crate + 4 endpoint + LeanWorkerCard)"
  , "1d02288 ProblemAtom migration + verification_jobs 영속"
  , "499aa07 lean_worker_logs 6 kind / 4 level"
  , "2e18266 build optimization Tier 1+2 (cargo-chef + mathlib stage)"
  , "be4d4f2 axum 0.8 hotfix + 3-layer guard"
  , "be3cb26 lean-verify-worker → lean-judge 분리 Phase 1-4 (자체 lakefile + toolchain v4.30.0-rc2)" ]

theorem g_six_origin_commits : originCommits.length = 6 := by decide

end LongTermMemory.Domain.JudgeOriginHistory
