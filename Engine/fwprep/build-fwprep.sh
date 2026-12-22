#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds upstream tiann/iDroid tools/fwprep for both host and Linux ARM64
# (for staging inside Darwinarium's minimal Linux guest VM).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
IDROID_SRC="${IDROID_SRC:-/home/antigravity/refs/iDroid}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/artifacts}"

if [ ! -f "$IDROID_SRC/tools/fwprep/go.mod" ]; then
  echo "error: iDroid tools/fwprep not found at $IDROID_SRC/tools/fwprep" >&2
  exit 1
fi

mkdir -p "$OUT_DIR/host" "$OUT_DIR/linux-arm64"

echo "[darwinarium] Building host fwprep..."
(
  cd "$IDROID_SRC/tools/fwprep"
  GOTOOLCHAIN=auto CGO_ENABLED=1 ./with-apfs.sh build -trimpath -ldflags="-s -w" -o "$OUT_DIR/host/fwprep" .
)
file "$OUT_DIR/host/fwprep"
ls -lh "$OUT_DIR/host/fwprep"

if command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
  echo "[darwinarium] Cross-compiling linux/arm64 fwprep..."
  # Note: pure-Go build if arm64 zlib headers are absent, or CGO_ENABLED=1 if present
  if [ -f /usr/aarch64-linux-gnu/include/zlib.h ] || [ -f /usr/include/aarch64-linux-gnu/zlib.h ]; then
    (
      cd "$IDROID_SRC/tools/fwprep"
      GOTOOLCHAIN=auto GOOS=linux GOARCH=arm64 CGO_ENABLED=1 CC=aarch64-linux-gnu-gcc \
        ./with-apfs.sh build -trimpath -ldflags="-s -w" -o "$OUT_DIR/linux-arm64/fwprep" .
    )
    file "$OUT_DIR/linux-arm64/fwprep"
    ls -lh "$OUT_DIR/linux-arm64/fwprep"
  else
    echo "[darwinarium] Note: libz-dev:arm64 not installed on host; linux/arm64 fwprep builds natively on ubuntu-24.04-arm runner in CI."
  fi
fi
