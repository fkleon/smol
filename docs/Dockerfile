# ---------------------------------------------------------------------------
# Build image for the smol Go SDK runtime bundle
#
#   docker build -f docs/Dockerfile -t smol-build .
#   docker compose up build
#
# Requires the smolvm engine repo at the repository root (one level above smol/).
# Mount both repos as bind mounts; the builder uses them directly.
# ---------------------------------------------------------------------------
FROM rust:1.100-trixie

# ── System packages ────────────────────────────────────────────────────────
RUN apt-get update && apt-get install -y --no-install-recommends \
        git git-lfs curl ca-certificates \
        musl-tools musl-dev \
        zstd e2fsprogs patchelf \
        file jq \
    && rm -rf /var/lib/apt/lists/*

# ── Cargo-make (build orchestration) ───────────────────────────────────────
RUN cargo install cargo-make --locked

# ── Go toolchain ──────────────────────────────────────────────────────────
RUN curl -fsSL https://go.dev/dl/go1.27.4.linux-amd64.tar.gz | tar -C /usr/local -xzf -

# ── Crane (OCI image helpers, used by rootfs build) ────────────────────────
RUN curl -fsSL https://github.com/google/go-containerregistry/releases/download/v0.22.1/go-containerregistry_Linux_x86_64.tar.gz \
    | tar -xz -C /usr/local/bin crane

# ── Environment ────────────────────────────────────────────────────────────
ENV PATH="/usr/local/go/bin:${PATH}" \
    GOPATH="/go" \
    CARGO_HOME="/cargo"

RUN mkdir -p /cargo /go/pkg/mod/cache

WORKDIR /workspace
