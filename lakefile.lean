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

/-! LongTermMemory — judge service 의 origin/pitfalls/sessions 기억 라이브러리.
    math-pick 에서 추출/응축된 judge 본질 기억 (2026-04-22 ~ 05-05) + 분리 이후 새 기억.
    srcDir 은 "." 으로 두어 module 이름이 `LongTermMemory.MemorySchema` 등으로 노출됨. -/
lean_lib LongTermMemory where
  srcDir := "."
  roots := #[`LongTermMemory.MemorySchema,
             `LongTermMemory.Domain.JudgeOriginHistory,
             `LongTermMemory.Domain.JudgeOriginPitfalls]
