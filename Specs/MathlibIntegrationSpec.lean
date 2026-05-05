import Common
import JudgeSpec

set_option autoImplicit true

namespace LeanJudge.MathlibIntegration

open LeanJudge.Common
open LeanJudge.Spec

/-! # Mathlib Integration Spec — lean-judge service

`lean-judge` 가 Mathlib 을 쓸 수 있도록 하는 **불변식만** 타입으로 고정.
구현 세부는 `Dockerfile` + `src/verifier.rs` 가 담당.

## 아키텍처
- `mathlib-shell/` (lake project) 를 Docker 이미지에 베이크
- `lake exe cache get` 으로 Mathlib `.olean` pre-build
- 런타임 `LEAN_PATH` 환경변수로 cached `.olean` 경로 주입
- `lean` 직접 호출 (lake 매번 부르지 않음 — 속도)
- Semaphore 로 동시 실행 제한 → 메모리 보호
-/

-- =============================================================================
-- 1. 동시성 한계
-- =============================================================================

/-- 동시 `lean` 프로세스 수 상한. 각 프로세스 ~500MB-1GB. -/
def maxConcurrentVerifies : Nat := 3

theorem concurrency_positive : maxConcurrentVerifies > 0 := by decide

theorem concurrency_memory_safe :
    maxConcurrentVerifies * 1 ≤ 8 := by decide

-- =============================================================================
-- 2. Lean 버전 pinning (mathlib-shell + Dockerfile + 자체 lean-toolchain 정합)
-- =============================================================================

/-- Lean toolchain 고정 버전. Docker ARG LEAN_VERSION + mathlib-shell/lean-toolchain
    + lean-judge/lean-toolchain 모두 일치해야 함. -/
def pinnedLeanVersion : String := "v4.30.0-rc2"

theorem pinned_version_valid_prefix :
    pinnedLeanVersion.startsWith "v4." = true := by native_decide

-- =============================================================================
-- 3. Mathlib 캐시 경로 (Dockerfile stage 가 베이크한 위치)
-- =============================================================================

def mathlibProjectRoot : String := "/opt/mathlib-shell"

def mathlibLeanSearchDirs : List String :=
  [ "/opt/mathlib-shell/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/mathlib/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/batteries/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/aesop/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/Qq/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/importGraph/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/proofwidgets/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/Cli/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/LeanSearchClient/.lake/build/lib"
  , "/opt/mathlib-shell/.lake/packages/plausible/.lake/build/lib"
  ]

theorem search_dirs_non_empty :
    mathlibLeanSearchDirs.length > 0 := by decide

theorem search_dirs_all_absolute :
    mathlibLeanSearchDirs.all (fun p => p.startsWith "/opt/") = true := by native_decide

-- =============================================================================
-- 4. Verdict 매핑 (Mathlib 실패 → 기존 Verdict)
-- =============================================================================

inductive MathlibFailureCause where
  | moduleNotFound      -- import Mathlib.X 실패
  | versionMismatch     -- Mathlib olean 이 현 Lean 버전과 안 맞음
  | timeoutCompile      -- import 자체로 timeout
  | tacticFailed        -- 기존 tactic 실패
  deriving BEq, DecidableEq, Repr

def MathlibFailureCause.toVerdict : MathlibFailureCause → Verdict
  | .moduleNotFound  => .buildFailure
  | .versionMismatch => .buildFailure
  | .timeoutCompile  => .timeout
  | .tacticFailed    => .buildFailure

theorem module_not_found_is_build_failure :
    MathlibFailureCause.moduleNotFound.toVerdict = .buildFailure := by decide

theorem timeout_maps_to_timeout :
    MathlibFailureCause.timeoutCompile.toVerdict = .timeout := by decide

-- =============================================================================
-- 5. tempdir 격리 불변식
-- =============================================================================

/-- 동시 verify 가 서로의 임시 파일을 침범하지 않아야 함. -/
def tempDirIsolated : Bool := true

theorem isolated_invariant : tempDirIsolated = true := by decide

-- =============================================================================
-- 6. Import 정책 (런타임 강제 권장)
-- =============================================================================

def allowedImportPrefixes : List String :=
  [ "Mathlib.Tactic"
  , "Mathlib.Analysis"
  , "Mathlib.Algebra"
  , "Mathlib.Combinatorics"
  , "Mathlib.Data.Real"
  , "Mathlib.Data.Nat"
  , "Mathlib.Data.Int"
  , "Mathlib.Data.Rat"
  , "Mathlib.MeasureTheory"
  , "Mathlib.NumberTheory"
  , "Mathlib.Topology"
  ]

theorem allowed_prefixes_count :
    allowedImportPrefixes.length = 11 := by decide

theorem allowed_prefixes_all_mathlib :
    allowedImportPrefixes.all (fun p => p.startsWith "Mathlib.") = true := by native_decide

-- =============================================================================
-- 7. Shell 파일 이름
-- =============================================================================

def mathlibShellModule : String := "MathlibShell"

def mathlibShellImports : List String :=
  [ "Mathlib.Tactic"
  , "Mathlib.Data.Real.Basic"
  , "Mathlib.Data.Nat.Basic"
  , "Mathlib.Data.Int.Basic"
  , "Mathlib.Analysis.SpecialFunctions.Pow.Real"
  ]

theorem shell_imports_count :
    mathlibShellImports.length = 5 := by decide

end LeanJudge.MathlibIntegration
