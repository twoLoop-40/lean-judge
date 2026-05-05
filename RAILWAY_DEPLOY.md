# Railway Deploy Guide — lean-judge

Spec: `Specs/JudgeSpec.lean`

## 두 기능

1. **Verify** — 단순 lean compile (기존 호환)
2. **Judge** — verify-fix-verify loop (DeepSeek V4.0 내장)

## 전제

- 기존 Railway project (`math-pick`) 에 backend service 가 이미 배포되어 있음
- 같은 project 내에 lean-judge 가 **별도 service** 로 존재 (내부 DNS `*.railway.internal` 활용)
- ★ 2026-05-05 부터 별도 repo (`twoLoop-40/lean-judge`) 로 분리됨 (이전: math-pick monorepo 의 `lean-judge/` 하위)

## 기존 service 의 source 변경 (2026-05-05 분리 시)

이미 service 가 살아 있다면 **삭제하지 말고 source 만 변경** (env / 내부 DNS / 빌드 캐시 보존):

1. Railway dashboard → 해당 service → Settings 탭
2. **Source** 섹션:
   - GitHub Repo: `twoLoop-40/math-pick` → `twoLoop-40/lean-judge`
   - Root Directory: `lean-judge` → 비움 (또는 `/`)
3. **Save** → 자동으로 새 빌드 trigger
4. 빌드 SUCCESS 확인 후 backend env 가 같은 internal hostname 가리키는지만 검증

## 신규 service 생성 절차 (처음 만들 때)

1. Railway dashboard → 현재 project → **New → GitHub Repo → `twoLoop-40/lean-judge`**
2. Service settings:
   - **Root Directory**: 비움 (별도 repo 라 필요 없음)
   - **Dockerfile Path**: `Dockerfile` (railway.toml 에 이미 명시)
3. Environment variables (service 의 Variables 탭):
   ```
   PORT=8001
   WORKER_ID=judge-prod-1            # (선택, 미설정 시 자동 UUID)
   RUST_LOG=info
   DEEPSEEK_API_KEY=<sk-...>          # /judge fix loop 용 (verify only 면 미설정 OK)
   SUPABASE_URL=<judge-db-url>        # judge.* schema 접근
   SUPABASE_SERVICE_KEY=<key>
   ```
4. Networking:
   - Public domain: **생성 불필요** (내부 전용)
   - Private networking: 자동 활성 (same-project services 간 TCP)
   - Internal hostname: `<service-name>.railway.internal` (예: `lean-judge.railway.internal:8001`)

## 기존 backend service 추가 env

backend service Variables 에 다음 3개 추가/확인 (LEAN_WORKER_* 도 호환 유지):

```
LEAN_JUDGE_URL=http://lean-judge.railway.internal:8001
LEAN_JUDGE_CALLBACK_BASE=https://<backend-public-domain>.up.railway.app
LEAN_JUDGE_CALLBACK_TOKEN=<strong-random-secret>
```

- `LEAN_JUDGE_URL` — 내부 DNS (http, https 아님). 기존 `LEAN_WORKER_URL` 도 fallback.
- `LEAN_JUDGE_CALLBACK_BASE` — service → backend 콜백용 공개 URL
- `LEAN_JUDGE_CALLBACK_TOKEN` — 콜백 bearer 검증용 secret

## 배포 후 확인

1. **Service health**: `GET /health` → `{"ok": true, "service": "lean-judge"}`
2. **End-to-end (verify)**: `/admin/llm-naturality` → Lean Worker 탭 →
   ```
   theorem t : 1 + 1 = 2 := by decide
   ```
   → `verdict: ok`
3. **End-to-end (judge)**: 같은 곳에서
   ```
   theorem t : 1 + 1 = 2 := by sorry
   ```
   + `withFix: true` → DeepSeek 가 sorry 자동 교체 → `verdict: ok, attempts_used: 2`
4. **로그 영속**: Worker Logs 탭에서 callback_failure **미증가** 확인

## 빌드 시간 주의

Dockerfile stage 2 에서 elan + Lean 4 v4.30.0-rc2 toolchain 다운로드 (약 400MB, 5~10분).
이후 image layer cache 로 재빌드 수 초.
