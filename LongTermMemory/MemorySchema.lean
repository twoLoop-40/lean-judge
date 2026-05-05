-- MemorySchema: Long-term memory type system for lean-judge.
-- math-pick 본가에서 추출 (slim version) — Session/Day records 는 분리 시점에 제거됨
-- (judge service 가 자체 SessionRecord 형식이 필요해지면 별도로 정의하라).
-- 보존 type: Maturity, Stability, Context, SemanticMemory, ProceduralMemory,
--           EpisodicMemory, TaskStatus, TaskMemory.
set_option autoImplicit true

namespace LongTermMemory.MemorySchema

-- ============================================================================
-- Core types
-- ============================================================================

/-- Memory maturity level -/
inductive Maturity where
  | raw          -- just captured, unverified
  | consolidated -- verified, integrated
  | archived     -- superseded or historical
  deriving BEq, DecidableEq, Repr

/-- Stability score: 0-100 -/
structure Stability where
  val : Nat
  valid : val ≤ 100
  deriving Repr

instance : BEq Stability where
  beq a b := a.val == b.val

/-- Memory context -/
structure Context where
  project : Option String := none
  tags    : List String   := []
  deriving Repr

-- ============================================================================
-- Memory types
-- ============================================================================

/-- Semantic memory: a known fact -/
structure SemanticMemory where
  fact      : String
  domain    : Option String  := none
  source    : Option String  := none
  stability : Stability      := ⟨50, by omega⟩
  maturity  : Maturity       := .raw
  deriving Repr

/-- Procedural memory: how to do something -/
structure ProceduralMemory where
  skill        : String
  steps        : List String
  commonErrors : List String   := []
  context      : Context       := {}
  deriving Repr

/-- Episodic memory: what happened -/
structure EpisodicMemory where
  what    : String
  when_   : String
  context : Context     := {}
  outcome : Option String := none
  deriving Repr

/-- Task status -/
inductive TaskStatus where
  | Completed | Active | Pending | Blocked
  deriving BEq, DecidableEq, Repr

/-- Task memory -/
structure TaskMemory where
  task   : String
  status : TaskStatus
  notes  : Option String := none
  deriving Repr

end LongTermMemory.MemorySchema
