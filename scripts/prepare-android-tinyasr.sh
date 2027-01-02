#!/usr/bin/env bash
set -euo pipefail

# Cross-compiles Telegram's TinyASR Rust library (Apache-2.0) into static libraries for Android ABIs.
# Prerequisites: rustup (https://rustup.rs)

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/third_party/tinyasr-src"
OUT="$ROOT/third_party/tinyasr"
# TinyASR 0.2.0, the same source as shared/assets/tinyasr*.wasm. Older builds cannot
# read the "en" pack, so keep this, the wasm files and shared/catalog.json in step.
REV="1aeee83863b9fd795a8b994965d379735dfdab67"

if ! command -v cargo >/dev/null 2>&1; then
  echo "Error: Rust/cargo not found. Install via: curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh" >&2
  exit 1
fi

if [ ! -d "$SRC/.git" ]; then
  git init -q "$SRC"
  git -C "$SRC" remote add origin https://github.com/dkaraush/tinyasr.git
fi
if [ "$(git -C "$SRC" rev-parse -q --verify HEAD || true)" != "$REV" ]; then
  # Without blobs, because the repository also holds more than 1 GB of models.
  git -C "$SRC" fetch --depth 1 --filter=blob:none origin "$REV"
  git -C "$SRC" sparse-checkout set --no-cone '/*' '!/models/'
  git -C "$SRC" checkout -q --detach "$REV"
fi

mkdir -p "$OUT/include"
cp "$SRC/include/tinyasr.h" "$SRC/include/tinylid.h" "$OUT/include/"

build_abi() {
  local abi="$1" target="" flags=""
  case "$abi" in
    arm64-v8a)   target="aarch64-linux-android" ;;
    armeabi-v7a) target="armv7-linux-androideabi"; flags="-C target-feature=+neon" ;;
    x86_64)      target="x86_64-linux-android" ;;
    *) echo "Unknown ABI: $abi" >&2; exit 1 ;;
  esac
  rustup target add "$target"
  RUSTFLAGS="$flags" cargo build \
    --manifest-path "$SRC/Cargo.toml" \
    --release \
    --features c-api \
    --target "$target"
  mkdir -p "$OUT/$abi"
  cp "$SRC/target/$target/release/libtinyasr.a" "$OUT/$abi/libtinyasr.a"
  echo "Built $OUT/$abi/libtinyasr.a"
}

if [ $# -eq 0 ]; then
  set -- arm64-v8a x86_64
fi

for abi in "$@"; do
  build_abi "$abi"
done
