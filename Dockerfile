# =============================================================================
# Stage 1a: Rust dependency planner (cargo-chef recipe)
# =============================================================================
# Cargo.toml + Cargo.lock 만으로 dependency tree 를 추출 → src/ 와 무관한 layer.
FROM rust:1.92-slim AS chef
RUN cargo install cargo-chef --locked
WORKDIR /app

FROM chef AS planner
COPY Cargo.toml Cargo.lock* ./
COPY src/ src/
RUN cargo chef prepare --recipe-path recipe.json

# =============================================================================
# Stage 1b: Rust builder — deps 캐싱 + binary 빌드
# =============================================================================
FROM chef AS builder
RUN apt-get update && apt-get install -y pkg-config libssl-dev && rm -rf /var/lib/apt/lists/*

# recipe.json 만으로 dependencies 빌드 — Cargo.toml/Cargo.lock 변경 없으면 layer cache hit.
COPY --from=planner /app/recipe.json recipe.json
RUN cargo chef cook --release --recipe-path recipe.json

# 그 다음 본 source 컴파일 — src/ 한 줄 변경에도 deps 캐시는 유지됨.
COPY Cargo.toml Cargo.lock* ./
COPY src/ src/
RUN cargo build --release

# =============================================================================
# Stage 2: Mathlib cache — pre-built olean (~2 GB) + MathlibShell 빌드
# =============================================================================
# Spec: Specs/Lean4Pipeline/MathlibIntegrationSpec.lean §3 mathlibLeanSearchDirs
FROM debian:trixie-slim AS mathlib-cache

RUN apt-get update && apt-get install -y \
      ca-certificates curl git \
      libstdc++6 libc6-dev \
    && rm -rf /var/lib/apt/lists/*

ARG LEAN_VERSION=v4.30.0-rc2
RUN curl -sSf https://raw.githubusercontent.com/leanprover/elan/master/elan-init.sh \
      -o /tmp/elan-init.sh && \
    sh /tmp/elan-init.sh -y --default-toolchain "leanprover/lean4:${LEAN_VERSION}" --no-modify-path && \
    rm /tmp/elan-init.sh

ENV PATH="/root/.elan/bin:${PATH}"
RUN lean --version

WORKDIR /opt/mathlib-shell

# (Tier 2) lakefile + toolchain + manifest 만 먼저 COPY → mathlib 변경 없으면 layer cache hit.
# manifest 가 mathlib commit hash 를 고정하므로 deterministic build.
COPY mathlib-shell/lakefile.toml mathlib-shell/lean-toolchain mathlib-shell/lake-manifest.json ./
RUN lake update mathlib
RUN lake exe cache get

# 그 다음 source 만 COPY — MathlibShell.lean 변경 시 위 두 layer 는 캐시 hit.
COPY mathlib-shell/MathlibShell.lean ./
RUN lake build MathlibShell

# =============================================================================
# Stage 3: Runtime — minimal Debian + Lean toolchain + Mathlib cache (~10 GB)
# =============================================================================
FROM debian:trixie-slim

RUN apt-get update && apt-get install -y \
      ca-certificates curl git \
      libstdc++6 libc6-dev \
    && rm -rf /var/lib/apt/lists/*

# 런타임에도 lean + lake 가 PATH 에 있어야 함 (verifier.rs 가 `lean` 직접 호출).
COPY --from=mathlib-cache /root/.elan /root/.elan
ENV PATH="/root/.elan/bin:${PATH}"
RUN lean --version

# Mathlib 캐시 베이크 — 워커 첫 요청부터 즉시 import 가능.
COPY --from=mathlib-cache /opt/mathlib-shell /opt/mathlib-shell

# Worker 시작 시 `lake env printenv LEAN_PATH` 를 이 프로젝트에서 실행해
# canonical LEAN_PATH 를 캡처한다 (하드코딩보다 정확).
ENV MATHLIB_PROJECT_ROOT=/opt/mathlib-shell

COPY --from=builder /app/target/release/lean-judge /usr/local/bin/

ENV PORT=8001
EXPOSE 8001
CMD ["lean-judge"]
