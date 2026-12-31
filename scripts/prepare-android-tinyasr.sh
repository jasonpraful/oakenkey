#!/usr/bin/env bash
set -euo pipefail

# Cross-compiles Telegram's TinyASR Rust library (Apache-2.0) into static libraries for Android ABIs.
# Prerequisites: rustup (https://rustup.rs)

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/third_party/tinyasr-src"
OUT="$ROOT/third_party/tinyasr"

if ! command -v cargo >/dev/null 2>&1; then
  echo "Error: Rust/cargo not found. Install via: curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh" >&2
  exit 1
fi

if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 https://github.com/dkaraush/tinyasr.git "$SRC"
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
