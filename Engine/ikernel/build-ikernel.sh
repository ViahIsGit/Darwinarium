#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Cross-compiles upstream tiann/iDroid ikernel as a static ARM64 Linux binary
# suitable for running inside Darwinarium's embedded minimal Linux ARM64 VM.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
IDROID_SRC="${IDROID_SRC:-/home/antigravity/refs/iDroid}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build/ikernel-arm64}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/artifacts/linux-arm64}"

if [ ! -f "$IDROID_SRC/CMakeLists.txt" ]; then
  echo "error: iDroid source not found at $IDROID_SRC (set IDROID_SRC)" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR" "$OUT_DIR"

HOST_ARCH="$(uname -m)"
CMAKE_ARGS=(
  -S "$IDROID_SRC"
  -B "$BUILD_DIR"
  -G Ninja
  -DCMAKE_BUILD_TYPE=RelWithDebInfo
)

if [ "$HOST_ARCH" != "aarch64" ] && [ "$HOST_ARCH" != "arm64" ]; then
  CMAKE_ARGS+=(-DCMAKE_TOOLCHAIN_FILE="$SCRIPT_DIR/toolchain-aarch64-linux-gnu.cmake")
  STRIP_BIN="aarch64-linux-gnu-strip"
else
  STRIP_BIN="strip"
fi

echo "[darwinarium] Configuring ikernel (host=$HOST_ARCH -> target=linux/aarch64 static)..."
cmake "${CMAKE_ARGS[@]}"

echo "[darwinarium] Building ikernel..."
cmake --build "$BUILD_DIR" --target ikernel

cp -f "$BUILD_DIR/ikernel" "$OUT_DIR/ikernel"
"$STRIP_BIN" "$OUT_DIR/ikernel"

echo "[darwinarium] Built static ARM64 ikernel:"
file "$OUT_DIR/ikernel"
ls -lh "$OUT_DIR/ikernel"
sha256sum "$OUT_DIR/ikernel" > "$OUT_DIR/ikernel.sha256"
cat "$OUT_DIR/ikernel.sha256"
