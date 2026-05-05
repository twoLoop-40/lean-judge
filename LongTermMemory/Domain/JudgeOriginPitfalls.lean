-- Domain/JudgeOriginPitfalls: lean-judge 작성 중 부딪힌 Lean 4 / Rust 함정 모음.
-- math-pick 모태 시기 (2026-04-22 ~ 2026-05-05) 에 실제로 발생한 함정만 외화.
-- lean-judge 별도 repo 로 이주한 후에도 같은 함정 재발 시 즉시 회피하기 위한 single source.

import LongTermMemory.MemorySchema
set_option autoImplicit true
open LongTermMemory.MemorySchema
namespace LongTermMemory.Domain.JudgeOriginPitfalls

-- =============================================================================
-- 1. 함정 카탈로그 (네 종, 각각 실제 발생 + 회피 패턴 검증됨)
-- =============================================================================

inductive JudgePitfall where
  | dotNotationCrossNamespace      -- def Verdict.toWire 가 다른 namespace 에 있으면 v.toWire 실패
  | decidableInListMembership      -- (x ∈ list) = true 에서 by decide stuck → .contains 우회
  | axum08PathCapturePanic         -- axum 0.7→0.8: route(":id") panic crash (cargo check 못 잡음)
  | nativeDecideListCountSync      -- list 추가 시 expected count theorem 동시 갱신 누락 → lake build fail
  | dottedNotationDecideEnumCmp    -- t.method = .someCtor 시 decide 실패 (full qualified 또는 match 필요)
  deriving BEq, DecidableEq, Repr

def allPitfalls : List JudgePitfall :=
  [ .dotNotationCrossNamespace
  , .decidableInListMembership
  , .axum08PathCapturePanic
  , .nativeDecideListCountSync
  , .dottedNotationDecideEnumCmp ]

theorem g_five_pitfalls : allPitfalls.length = 5 := by decide

-- =============================================================================
-- 2. 각 함정의 카테고리 (Lean 4 vs Rust)
-- =============================================================================

inductive PitfallCategory where
  | lean4 | rust
  deriving BEq, DecidableEq, Repr

def pitfallCategory : JudgePitfall → PitfallCategory
  | .dotNotationCrossNamespace   => .lean4
  | .decidableInListMembership   => .lean4
  | .axum08PathCapturePanic      => .rust
  | .nativeDecideListCountSync   => .lean4
  | .dottedNotationDecideEnumCmp => .lean4

/-- Lean 4 함정 4 / Rust 함정 1 — Lean 4 가 압도적. -/
theorem g_four_lean4_pitfalls :
    (allPitfalls.filter (fun p =>
      match pitfallCategory p with | .lean4 => true | .rust => false)).length = 4 := by decide

theorem g_one_rust_pitfall :
    (allPitfalls.filter (fun p =>
      match pitfallCategory p with | .rust => true | .lean4 => false)).length = 1 := by decide

-- =============================================================================
-- 3. 함정 description (functor → String)
-- =============================================================================

def pitfallDescription : JudgePitfall → String
  | .dotNotationCrossNamespace =>
      "type 이 namespace A 에 정의되었는데, 다른 namespace B 에서 def Type.method 추가 후 " ++
      "v.method 로 dot notation 호출 시 'unknown identifier' 컴파일 실패. " ++
      "원인: Lean 4 dot notation 은 type 의 fully qualified name (A.Type) 기준 lookup → A.Type.method 만 검색. " ++
      "B.Type.method 는 lookup miss. " ++
      "★ 실제 발생: namespace LeanJudge.Common 의 inductive Verdict 에 " ++
      "namespace LeanJudge.Judge 에서 def Verdict.toWire 추가."
  | .decidableInListMembership =>
      "(x ∈ list) = true 형태의 theorem 에서 by decide 가 stuck (또는 timeout). " ++
      "원인: Membership.mem 의 Decidable instance 가 List 에서 자동 합성될 때 " ++
      "trigger 안 되는 경우 발생 (정확한 조건은 'masked' — Lean 버전 의존, 우리 케이스 v4.30.0-rc2). " ++
      "★ 실제 발생: theorem h : (Kind.a ∈ allowedKinds) = true := by decide → 무한 hang."
  | .axum08PathCapturePanic =>
      "axum 0.7: Router::new().route(\"/corpus/:id\", get(...)) ✓ / " ++
      "axum 0.8: Router::new().route(\"/corpus/{id}\", get(...)) ✓ — " ++
      "axum 0.8 에서 :id 사용 시 'Path segments must not start with `:`. For capture groups, use `{capture}`.' " ++
      "panic 발생. " ++
      "★ 핵심 한계: route(path: &str) 가 string literal — cargo check 못 잡음. " ++
      "★ runtime startup panic 만 발생 → production deploy 후 첫 startup 시 crash."
  | .nativeDecideListCountSync =>
      "List 정의 (e.g., def keywords : List String := [...]) 에 항목 추가 후, " ++
      "기존 theorem 'keywords.length = N' 의 N 갱신 누락 → lake build fail. " ++
      "원인: native_decide 의 expected count theorem 은 list 길이를 hardcode 하므로 list 변경 시 동기화 필수. " ++
      "★ 실제 발생: structureKeywords 6 → 18 추가 시 allLenient 87 → 99 theorem 갱신."
  | .dottedNotationDecideEnumCmp =>
      "structure / inductive 의 method 가 enum 반환 시, t.method = .someCtor 형식으로 비교하면 " ++
      "by decide 가 elaboration 단계에서 실패. " ++
      "원인: dot notation '.someCtor' 가 expected type 추론에서 ambiguous → decide 가 reduce 못 함. " ++
      "★ 실제 발생: ProblemAtomTable.rlsPolicy t = .serviceOnly 형식 — explicit 으로 변경 필요."

def pitfallWorkaround : JudgePitfall → String
  | .dotNotationCrossNamespace =>
      "★ Pattern 1 (권장): plain function 으로 정의. " ++
      "  def verdictToWire : Verdict → String := ... (def Verdict.toWire 아님). " ++
      "  use site: verdictToWire v (v.toWire 아님). " ++
      "★ Pattern 2: type 과 같은 namespace 안에서 def Type.method 재정의 (가능한 경우). " ++
      "★ Trigger: 다른 namespace 에 def Type.method 작성 시 즉시 plain function 으로 전환."
  | .decidableInListMembership =>
      "★ Pattern 1 (권장): list.contains x = true 로 변경. " ++
      "  List.contains 는 BEq 만 요구 → decide 안전. deriving BEq 필수 (없으면 .contains 자체 error). " ++
      "★ Pattern 2: explicit pattern match — by cases x with | a => decide | b => decide ... " ++
      "★ 외화 시 항상 .contains 우선. (x ∈ list) = true 사용 시 by decide 동작 즉시 검증 후 채택."
  | .axum08PathCapturePanic =>
      "★ 3-layer guard 패턴 (be4d4f2 에서 정립): " ++
      "(1) Spec theorem — endpoint.path 가 ':' 시작 없거나 '{' 포함 — lake build native_decide 검증. " ++
      "(2) Rust unit test — #[test] fn router_constructs_without_panic { let _ = router(); } cargo test 가 panic 검출. " ++
      "(3) Migration / naturality spec — Spec ↔ Code 1:1 path 일치. " ++
      "★ 일반화: 다른 string-typed API (CSS selector / SQL fragment / regex / URL pattern) 에도 동일 패턴 적용."
  | .nativeDecideListCountSync =>
      "★ list 추가 시 expected count theorem 도 동시 갱신. " ++
      "★ 가능하면 abbrev expectedCount := list.length 로 정의 → theorem 자동 동기화 (의존타입 패턴). " ++
      "★ Test workflow: 1) list 변경 → 2) lake build → 3) length error 확인 → 4) theorem N 갱신 → 5) lake build PASS."
  | .dottedNotationDecideEnumCmp =>
      "★ Pattern 1 (권장): full-qualified 비교 — TypeName.method t = TypeName.someCtor. " ++
      "★ Pattern 2: match 로 감싸 Bool 반환 — match t.method with | .someCtor => true | _ => false. " ++
      "★ Trigger: enum 반환 method 의 decide 비교 시 즉시 explicit 형식 사용."

-- =============================================================================
-- 4. Spec mirror 패턴 (가능한 경우)
-- =============================================================================

/-- 함정마다 Spec 차원에서 강제할 수 있는 mirror invariant 가 있는가? -/
def hasSpecMirror : JudgePitfall → Bool
  | .dotNotationCrossNamespace   => false  -- 컴파일 에러로만 잡힘 (Spec 차원 강제 불가)
  | .decidableInListMembership   => false  -- by decide 동작 자체가 spec 외부
  | .axum08PathCapturePanic      => true   -- usesAxum08PathCapture invariant + Rust unit test
  | .nativeDecideListCountSync   => true   -- abbrev expectedCount := list.length (의존타입)
  | .dottedNotationDecideEnumCmp => false  -- 작성 스타일 문제

theorem g_two_have_spec_mirror :
    (allPitfalls.filter hasSpecMirror).length = 2 := by decide

def pitfallSpecMirror : JudgePitfall → String
  | .axum08PathCapturePanic =>
      "def CorpusEndpoint.usesAxum08PathCapture (e : CorpusEndpoint) : Bool := " ++
      "let p := e.path; !p.contains ':' || p.contains '{'. " ++
      "theorem all_endpoints_axum_08 : ∀ e : CorpusEndpoint, e.usesAxum08PathCapture = true := by " ++
      "intro e; cases e <;> native_decide. " ++
      "★ Spec path 에 ':' 사용 시 lake build 의 native_decide 가 실패 → 같은 실수 재현 시 컴파일 차원 차단."
  | .nativeDecideListCountSync =>
      "abbrev expectedCount := someList.length. " ++
      "theorem g_list_count : someList.length = expectedCount := by decide. " ++
      "★ list 변경 시 expectedCount 자동 갱신 — N hardcode 회피."
  | _ => "Spec mirror 없음 (작성 스타일/컴파일 차원에서만 catch)."

-- =============================================================================
-- 5. 검증 방법 (각 함정이 어떤 단계에서 detect 되는가)
-- =============================================================================

inductive DetectionStage where
  | leanCompile     -- lake build / lean CLI 컴파일 시
  | rustCompile     -- cargo check
  | rustTest        -- cargo test
  | runtimeStartup  -- production deploy 후 startup
  | runtimeRequest  -- runtime request 처리 시
  deriving BEq, DecidableEq, Repr

/-- 자연 발생 detection stage (어떻게든 잡히는 첫 단계). -/
def naturalDetection : JudgePitfall → DetectionStage
  | .dotNotationCrossNamespace   => .leanCompile      -- unknown identifier
  | .decidableInListMembership   => .leanCompile      -- by decide stuck/timeout
  | .axum08PathCapturePanic      => .runtimeStartup   -- ★ 위험: cargo check 못 잡음
  | .nativeDecideListCountSync   => .leanCompile      -- length mismatch
  | .dottedNotationDecideEnumCmp => .leanCompile      -- decide failed to reduce

/-- runtimeStartup detection 은 production crash 위험 — 3-layer guard 로 끌어올려야 함. -/
def isRuntimeOnly : JudgePitfall → Bool
  | p => match naturalDetection p with
         | .runtimeStartup => true
         | .runtimeRequest => true
         | _               => false

theorem g_one_runtime_only :
    (allPitfalls.filter isRuntimeOnly).length = 1 := by decide

-- =============================================================================
-- 6. SemanticMemory 외화
-- =============================================================================

def factDotNotationCrossNamespace : SemanticMemory :=
  { fact := "Lean 4 함정: 다른 namespace 의 type 에 def Type.method 추가 시 dot notation v.method fail. " ++
           "원인: dot notation 은 type 의 fully qualified name 기준 lookup. " ++
           "★ 회피: plain function (verdictToWire : Verdict → String) 으로 정의 — 즉시 전환."
  , domain := some "lean-judge/pitfall/dot-notation"
  , source := some "Session_2026_05_05_01"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factDecidableInListMembership : SemanticMemory :=
  { fact := "Lean 4 함정: (x ∈ list) = true 에서 by decide stuck (또는 timeout). " ++
           "Membership.mem 의 Decidable instance 가 List 에서 자동 합성 시 trigger 안 됨 (조건 'masked'). " ++
           "★ 회피: list.contains x = true (List.contains 는 BEq 만 요구, decide 안전). deriving BEq 필수. " ++
           "★ 외화 시 항상 .contains 우선 — ∈ 사용 시 by decide 동작 즉시 검증 후 채택."
  , domain := some "lean-judge/pitfall/decidable-list"
  , source := some "Session_2026_05_05_01 + lean v4.30.0-rc2"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factAxum08PathCapture : SemanticMemory :=
  { fact := "Rust 함정: axum 0.7→0.8 path 문법 (':id' → '{id}'). " ++
           "★ 핵심 한계: route(path: &str) 가 string literal — cargo check 못 잡음. runtime startup panic 만 발생. " ++
           "★ 3-layer guard (be4d4f2 정립): " ++
           "(1) Spec theorem (lake build native_decide), " ++
           "(2) Rust unit test (router_constructs_without_panic, cargo test), " ++
           "(3) Migration spec naturality (Spec ↔ Code 1:1). " ++
           "★ 일반화: string-typed API (CSS selector / SQL fragment / regex / URL pattern) 에도 동일 패턴."
  , domain := some "lean-judge/pitfall/axum-08-path"
  , source := some "Session_2026_05_04_01 commit be4d4f2"
  , stability := ⟨95, by omega⟩
  , maturity := .consolidated }

def factNativeDecideListSync : SemanticMemory :=
  { fact := "Lean 4 함정: list 추가 시 expected count theorem 동시 갱신 누락 → lake build fail. " ++
           "★ 회피: abbrev expectedCount := list.length 로 정의 — list 변경 시 자동 동기화 (의존타입 패턴). " ++
           "★ Workflow: list 변경 → lake build → length error → N 갱신 → re-build."
  , domain := some "lean-judge/pitfall/native-decide-count"
  , source := some "Session_2026_05_02_04 structureKeywords 6→18"
  , stability := ⟨90, by omega⟩
  , maturity := .consolidated }

def factDottedNotationEnumCmp : SemanticMemory :=
  { fact := "Lean 4 함정: t.method = .someCtor 형식의 decide 비교가 elaboration 단계에서 실패. " ++
           "원인: dot notation '.someCtor' 가 expected type 추론에서 ambiguous → decide 가 reduce 못 함. " ++
           "★ 회피: full-qualified (TypeName.method t = TypeName.someCtor) 또는 match 로 Bool 반환."
  , domain := some "lean-judge/pitfall/dotted-decide-enum"
  , source := some "Session_2026_04_22_02 ProblemAtomMigrationSpec.rlsPolicy"
  , stability := ⟨90, by omega⟩
  , maturity := .consolidated }

def allPitfallSemantics : List SemanticMemory :=
  [ factDotNotationCrossNamespace
  , factDecidableInListMembership
  , factAxum08PathCapture
  , factNativeDecideListSync
  , factDottedNotationEnumCmp ]

theorem g_five_pitfall_facts : allPitfallSemantics.length = 5 := by decide

-- =============================================================================
-- 7. ProceduralMemory — 함정 회피 절차 (체크리스트)
-- =============================================================================

def pitfallAvoidanceProcedure : ProceduralMemory :=
  { skill := "lean-judge 작성 시 5 함정 회피 체크리스트"
  , steps :=
    [ "1. (dot notation) Type 정의가 namespace A 에 있으면 def Type.method 도 A 안에서만. " ++
      "다른 namespace 에서 method 추가 필요 시 plain function (typeMethod : Type → ...) 로 정의."
    , "2. (decidable list) 'membership' invariant 외화 시 항상 list.contains x = true 우선. " ++
      "(x ∈ list) = true 사용 시 by decide 동작 즉시 검증 후 채택. by decide stuck 시 .contains 변환."
    , "3. (axum 0.8 path) 신규 endpoint 작성 시 path 가 '{id}' 형식인지 즉시 확인. " ++
      "Spec theorem (usesAxum08PathCapture) + Rust unit test (router_constructs_without_panic) + " ++
      "Migration spec naturality 의 3-layer guard 즉시 적용."
    , "4. (native_decide count) list 추가 시 abbrev expectedCount := list.length 패턴 권장. " ++
      "hardcode N 사용 시 list 변경 후 lake build 즉시 돌려 length error 확인 + N 갱신."
    , "5. (dotted decide enum) enum 반환 method 의 decide 비교 시 explicit full-qualified 형식 또는 match 사용." ]
  , commonErrors :=
    [ "다른 namespace 에 def Verdict.toWire 추가 후 v.toWire 호출 → 'unknown identifier' (lake build fail)."
    , "(x ∈ list) = true 에 by decide 만 사용 → silent stuck (정확한 에러 없을 수도)."
    , "axum 0.8 ':id' 사용 → cargo check PASS 인데 production startup panic crash."
    , "list 변경 후 expected count theorem 갱신 누락 → length mismatch."
    , "deriving BEq 누락된 type 으로 .contains 사용 → 'no instance' error." ]
  , context := { project := some "lean-judge", tags := ["lean4-pitfall", "rust-pitfall", "dot-notation-cross-namespace", "decidable-list-membership", "axum-08-path-capture", "native-decide-list-count", "dotted-notation-decide-enum-cmp"] } }

-- =============================================================================
-- 8. EpisodicMemory — 함정 발견 시점 모음
-- =============================================================================

def pitfallEpisode : EpisodicMemory :=
  { what := "lean-judge 5 함정 외화. " ++
           "(1) dot notation cross-namespace — Session_2026_05_05_01 에서 Verdict.toWire 작성 중 발견. " ++
           "(2) Decidable ∈ List — Session_2026_05_05_01 에서 (k ∈ allowedKinds) = true 가 by decide stuck. " ++
           "(3) axum 0.8 path capture — Session_2026_05_04_01 commit 308fe90 후 production startup panic crash, " ++
           "be4d4f2 에서 3-layer guard 정립. " ++
           "(4) native_decide list count — Session_2026_05_02_04 structureKeywords 6→18 추가 시 expected 87→99 갱신. " ++
           "(5) dotted notation decide enum — Session_2026_04_22_02 ProblemAtomMigrationSpec rlsPolicy 작성 시. " ++
           "★ 4 Lean / 1 Rust. ★ 1 함정 (axum 0.8) 만 runtime-only — 3-layer guard 로 끌어올림."
  , when_ := "2026-04-22 ~ 2026-05-05"
  , context :=
    { project := some "lean-judge"
    , tags := ["lean4-pitfalls", "rust-pitfall", "three-layer-guard-instance", "compile-time-detection-preferred", "production-crash-axum-08"] }
  , outcome := some "5 함정 모두 회피 패턴 검증됨. 2 함정 (axum 0.8 / native_decide count) 은 Spec mirror 가능."
  }

end LongTermMemory.Domain.JudgeOriginPitfalls
