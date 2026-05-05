set_option autoImplicit true

namespace LeanJudge.Common

/-! # lean-judge 자체 Common types
    math-pick 의 `Specs/Common/Types.lean` 와 독립. self-contained. -/

abbrev JobId := String
abbrev CallerId := String
abbrev LeanCode := String
abbrev Timestamp := String  -- RFC3339

end LeanJudge.Common
