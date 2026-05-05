import Lake
open Lake DSL

/-! lean-judge 자체 lake project — math-pick 본체와 독립.
    Mathlib 의존 없음 (mathlib-shell/ 은 별도 sub-project, 빌드 시 워커가 사용). -/

package leanJudge where
  leanOptions := #[
    ⟨`autoImplicit, true⟩
  ]

@[default_target]
lean_lib Specs where
  srcDir := "Specs"
  roots := #[`Common,
             `JudgeSpec,
             `JudgeDbSpec,
             `MathlibIntegrationSpec]
