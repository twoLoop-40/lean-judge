# Railway Deploy Guide — lean-judge

Spec: `lean-judge/Specs/JudgeSpec.lean`

## 두 기능

1. **Verify** — 단순 lean compile (기존 호환)
2. **Judge** — verify-fix-verify loop (DeepSeek V4.0 내장)

## 전제

- 기존 Railway project 에 backend (`math-pick-backend`) 가 이미 배포되어 있음
- 같은 project 내에 lean-judge 를 **별도 service** 로 추가 (내부 DNS `*.railway.internal` 활용)

## 신규 service 생성 절차

1. Railway dashboard → 현재 project → **New → GitHub Repo → `twoLoop-40/math-pick`**
2. Service settings:
   - **Root Directory**: `lean-judge`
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
