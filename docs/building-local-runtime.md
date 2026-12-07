# Building the Go SDK Runtime Bundle Locally

The Go SDK downloads a platform-specific runtime bundle from GitHub releases on first use. To build it locally (for development, air-gapped hosts, or custom engine builds), follow these steps.

## Prerequisites

Install the required tooling:

```bash
# Rust toolchain + musl target for the guest agent
rustup target add x86_64-unknown-linux-musl

# musl-gcc compiler
sudo apt-get install -y musl-tools   # Debian/Ubuntu
# or: sudo dnf install musl-devel musl-gcc   # Fedora
# or: sudo pacman -S musl   # Arch

# Utilities
sudo apt-get install -y zstd e2fsprogs patchelf   # Debian/Ubuntu
# or: sudo dnf install zstd e2fsprogs patchelf   # Fedora

# Where the engine's libkrun libs live
# (ensure the smolvm engine repo is checked out with LFS)
```

## Step 1: Build the Go native core

```bash
cd /projects/smolvm/smol/sdk/go/native
export SMOLVM_LIB_DIR="/projects/smolvm/lib"
cargo build --release
```

Result: `target/release/libsmol_go.so` (or `.dylib` on macOS).

## Step 2: Build the guest agent and rootfs tarball

### 2a. Build the guest agent (size-optimized, static musl)

```bash
cd /projects/smolvm
cargo build --profile release-small \
  -p smolvm-agent \
  --target x86_64-unknown-linux-musl
```

Result: `target/x86_64-unknown-linux-musl/release-small/smolvm-agent`

### 2b. Build the agent rootfs tarball

```bash
cd /projects/smolvm
AGENT_BINARY="$(pwd)/target/x86_64-unknown-linux-musl/release-small/smolvm-agent" \
  HOME=/tmp \
  ./scripts/build-agent-rootfs.sh --arch x86_64 --crane-release

# Package into a tarball
tar -cf /tmp/agent-rootfs.tar -C target/agent-rootfs .

# Compress with zstd (smaller, faster to transfer)
zstd -19 -T0 -f /tmp/agent-rootfs.tar -o /tmp/agent-rootfs.tar.zst
```

**Notes:**
- `HOME=/tmp` avoids writing to `/.cache` (permission denied on restricted hosts).
- `--crane-release` is needed for the rootfs build script.

## Step 3: Assemble the npm platform bundle

The Go runtime bundle reuses the npm platform package's `native/` directory (which already contains `smol-vmm`, `libkrun`, `libkrunfw`, and the rootfs).

```bash
cd /projects/smolvm/smol/sdk/node

export SMOLVM_LIB_DIR="/workspace/lib/linux-x86_64"
export SMOLVM_HELPER="/projects/smolvm/target/release/smolvm"
export SMOLVM_ROOTFS_TAR="/tmp/agent-rootfs.tar.zst"
export SMOLVM_ENGINE_DIR="/projects/smolvm"

bash scripts/bundle-native.sh
```

Result: `sdk/node/native/linux-x64/{smol-vmm, agent-rootfs.tar.zst, libkrun.so, libkrunfw.so.5, ...}`

**Notes:**
- `SMOLVM_LIB_DIR` must point to the engine's per-platform lib directory (`lib/linux-x86_64/`), not the generic `lib/` root.
- `zstd`, `mkfs.ext4` (from `e2fsprogs`), and `patchelf` are recommended but non-fatal — missing them produces warnings.

## Step 4: Package the Go runtime bundle

```bash
cd /projects/smolvm/smol

bash sdk/go/scripts/bundle-runtime.sh \
  sdk/node/native/linux-x64 \
  sdk/go/native/target/release/libsmol_go.so \
  linux-x64 \
  go-runtime
```

**Note:** The lib path is `target/release/libsmol_go.so`, **not** `target/x86_64-unknown-linux-gnu/release/libsmol_go.so` (cargo's default target dir is skipped when using the default target).

Result: `go-runtime/smol-go-runtime-1.39.2-linux-x64.tar.gz`

Verify the contents:

```bash
tar -tf go-runtime/smol-go-runtime-1.39.2-linux-x64.tar.gz
# Should include: libsmol_go.so, smol-vmm, agent-rootfs.tar.zst, libkrun.so, libkrunfw.so.5
```

## Step 5: Use the bundle locally

The SDK expects an **unpacked** directory at `SMOLMACHINES_RUNTIME_DIR`. Extract the tarball:

```bash
mkdir -p /tmp/smol-runtime
tar -xzf go-runtime/smol-go-runtime-1.39.2-linux-x64.tar.gz \
  -C /tmp/smol-runtime

export SMOLMACHINES_RUNTIME_DIR=/tmp/smol-runtime/smols-go-runtime-1.39.2-linux-x64
go test ./...
```

**Important:** Do not point `SMOLMACHINES_RUNTIME_DIR` at the `.tar.gz` file itself. The SDK joins this path with `libsmol_go.so` directly — it does not auto-extract.

## Platform variations

Replace `linux-x64` with your platform slug:

| Platform | Slug | Library name |
|----------|------|-------------|
| Linux x86_64 | `linux-x64` | `libsmol_go.so` |
| Linux aarch64 | `linux-arm64` | `libsmol_go.so` |
| macOS Apple Silicon | `darwin-arm64` | `libsmol_go.dylib` |
| Windows x86_64 | `win32-x64` | `smol_go.dll` |

For cross-platform builds, set the `--target` flag in `cargo build` and use the corresponding output path.

## Troubleshooting

- **"local engine unavailable: download … HTTP 404"** — The SDK tried to download from GitHub because `SMOLMACHINES_RUNTIME_DIR` was not set or pointed to a missing directory. Set it to the unpacked bundle path.
- **"runtime bundle … has no libsmol_go.so"** — You pointed `SMOLMACHINES_RUNTIME_DIR` at the `.tar.gz` file instead of the extracted directory.
- **"libkrun dir not found"** — Set `SMOLVM_LIB_DIR` to the engine's per-platform lib directory (e.g., `lib/linux-x86_64/`).
- **Permission denied on `/.cache`** during rootfs build — Set `HOME=/tmp`.
