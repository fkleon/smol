#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# End-to-end build pipeline for the Go SDK runtime bundle.
# Called as the entrypoint from docker-compose.yml.
#
# Environment variables (set in docker-compose.yml):
#   PLATFORM      - target platform slug (linux-x64, darwin-arm64, etc.)
#   ARCH          - architecture (x86_64, aarch64)
#   SMOLVM_LIB_DIR       - engine lib dir
#   SMOLVM_HELPER        - built smolvm binary path
#   SMOLVM_ROOTFS_TAR    - rootfs tarball path
#   SMOLVM_ENGINE_DIR    - engine repo root
# ---------------------------------------------------------------------------
set -euo pipefail

PLATFORM="${PLATFORM:-linux-x64}"
ARCH="${ARCH:-x86_64}"

echo "=========================================="
echo "  smol Go SDK runtime bundle builder"
echo "  Platform: ${PLATFORM}"
echo "  Arch:     ${ARCH}"
echo "=========================================="

ENGINE_DIR="/workspace/engine"
SMOL_DIR="/workspace/smol"
OUT_DIR="${SMOL_DIR}/go-runtime"
mkdir -p "${OUT_DIR}"

# ── Step 0: Prepare git LFS ────────────────────────────────────────────────
echo ""
echo ">>> Step 0: Pulling git LFS files..."
cd "${ENGINE_DIR}"
git lfs pull || echo "  Warning: git lfs pull failed (LFS files may be missing)"

# ── Step 1: Build the guest agent (size-optimized, static musl) ────────────
echo ""
echo ">>> Step 1a: Building guest agent..."
cargo build --profile release-small \
  -p smolvm-agent \
  --target "${ARCH}-unknown-linux-musl"

AGENT_BINARY="${ENGINE_DIR}/target/${ARCH}-unknown-linux-musl/release-small/smolvm-agent"
echo "  Agent: ${AGENT_BINARY}"

# ── Step 2: Build the agent rootfs tarball ─────────────────────────────────
echo ""
echo ">>> Step 1b: Building agent rootfs..."
HOME=/tmp \
  "${ENGINE_DIR}/scripts/build-agent-rootfs.sh" \
  --arch "${ARCH}" \
  --crane-release

# Package into tarball + compress
rm -f /tmp/agent-rootfs.tar /tmp/agent-rootfs.tar.zst
tar -cf /tmp/agent-rootfs.tar -C "${ENGINE_DIR}/target/agent-rootfs" .
if command -v zstd &>/dev/null; then
  zstd -19 -T0 -f /tmp/agent-rootfs.tar -o /tmp/agent-rootfs.tar.zst
  echo "  Rootfs: /tmp/agent-rootfs.tar.zst"
else
  cp /tmp/agent-rootfs.tar /tmp/agent-rootfs.tar.zst
  echo "  Rootfs: /tmp/agent-rootfs.tar.zst (zstd not available, using uncompressed)"
fi

# ── Step 3: Build the Go native core ───────────────────────────────────────
echo ""
echo ">>> Step 2: Building Go native core..."
cd "${SMOL_DIR}/sdk/go/native"
export SMOLVM_LIB_DIR
cargo build --release
LIB_NAME="libsmol_go.so"
GO_LIB="${SMOL_DIR}/sdk/go/native/target/release/${LIB_NAME}"
echo "  Go lib: ${GO_LIB}"

# ── Step 4: Build the boot helper (smol-vmm) ───────────────────────────────
echo ""
echo ">>> Step 3: Building boot helper (smol-vmm)..."
cd "${ENGINE_DIR}"
export SMOLVM_LIB_DIR

if [ "$PLATFORM" = linux-x64 ] || [ "$PLATFORM" = linux-arm64 ]; then
  # Linux: cross-build with zig for glibc floor
  export USE_ZIG=1
  export ZIG_GLIBC=2.28
  cargo zigbuild --release \
    --target "${ARCH}-unknown-linux-gnu.2.28" \
    --bin smolvm
else
  # macOS: native build
  cargo build --release --target "${ARCH}-apple-darwin" --bin smolvm
fi

HELPER="${ENGINE_DIR}/target/${ARCH}-unknown-linux-gnu/release/smolvm"
if [ ! -f "${HELPER}" ]; then
  HELPER="${ENGINE_DIR}/target/release/smolvm"
fi
echo "  Helper: ${HELPER}"

# ── Step 5: Assemble npm platform bundle ───────────────────────────────────
echo ""
echo ">>> Step 4: Assembling npm platform bundle..."
cd "${SMOL_DIR}/sdk/node"
export SMOLVM_HELPER="${HELPER}"
export SMOLVM_ROOTFS_TAR="/tmp/agent-rootfs.tar.zst"
export SMOLVM_ENGINE_DIR

bash scripts/bundle-native.sh

NATIVE_DIR="${SMOL_DIR}/sdk/node/native/${PLATFORM}"
echo "  Native bundle: ${NATIVE_DIR}"

# ── Step 6: Package the Go runtime bundle ──────────────────────────────────
echo ""
echo ">>> Step 5: Packaging Go runtime bundle..."
cd "${SMOL_DIR}"
bash sdk/go/scripts/bundle-runtime.sh \
  "${NATIVE_DIR}" \
  "${GO_LIB}" \
  "${PLATFORM}" \
  "${OUT_DIR}"

echo ""
echo "=========================================="
echo "  Build complete!"
echo "  Output: ${OUT_DIR}/smol-go-runtime-*"
echo "=========================================="
echo ""
echo "To use locally:"
echo "  export SMOLMACHINES_RUNTIME_DIR=\$(tar -xzf ${OUT_DIR}/smol-go-runtime-*.tar.gz -C /tmp --strip-components=0 && find /tmp -name 'smol-go-runtime-*' -type d | head -1)"
echo "  go test ./..."
