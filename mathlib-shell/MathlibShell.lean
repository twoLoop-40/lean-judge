-- Mathlib-shell: worker 가 runtime 에 import 할 수 있는 Mathlib 모듈 선집합.
-- Docker stage 에서 이 파일이 빌드되면 해당 모듈의 `.olean` 이 캐시됨.
-- Spec: Specs/Lean4Pipeline/MathlibIntegrationSpec.lean §7 mathlibShellImports

import Mathlib.Tactic
import Mathlib.Data.Real.Basic
import Mathlib.Data.Nat.Basic
import Mathlib.Data.Int.Basic
import Mathlib.Analysis.SpecialFunctions.Pow.Real
