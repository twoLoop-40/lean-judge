# lean-judge Memory Index

별도 service repo 분리 후 기억 인덱스. math-pick 에서 추출된 judge 본질 origin
+ 분리 이후 새 작업 기록.

## Origin (math-pick 에서 추출 — 2026-04-22 ~ 05-05)

| File | Topic |
|------|-------|
| Domain/JudgeOriginHistory.lean | judge service 14일 origin (B-옵션 결정 → verify-fix-verify orchestrator → 6 phase 분리) |
| Domain/JudgeOriginPitfalls.lean | judge 코드 작성 시 부딪힌 Lean 4 / Rust 함정 모음 |

## Sessions (분리 이후 새 작업)

(아직 없음 — Phase 5 Railway service split 또는 R-phase 진입 시 추가)

## Cross-Reference

- math-pick LongTermMemory: `~/Projects/math-pick/LongTermMemory/MEMORY.md` (분리 이전 통합 history)
- 분리 이전 28개 기억은 math-pick 측에 그대로 남음 (judge 본질만 추출/응축됨)
- 분리 마이그 spec: `math-pick/Specs/Project/RepoMigrationSpec.lean` (s15-s18)
