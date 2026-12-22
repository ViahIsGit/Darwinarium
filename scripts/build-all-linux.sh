#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# End-to-end Linux build & verification pipeline for Darwinarium 0.1.0-alpha (Nebula).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

echo "=== [1/6] Generating Nebula Assets.xcassets & Darwinarium.xcodeproj ==="
python3 scripts/generate-assets.py
python3 scripts/generate-xcodeproj.py

echo "=== [2/6] Building and testing CDarwinariumBridge (C11, -Werror) ==="
mkdir -p .build
clang -std=c11 -Wall -Wextra -Werror \
  -IDarwinariumCore/Sources/CDarwinariumBridge/include \
  DarwinariumCore/Sources/CDarwinariumBridge/darwinarium_bridge.c \
  tests/test_c_bridge.c \
  -lpthread -o .build/test_c_bridge
./.build/test_c_bridge

echo "=== [3/6] Cross-compiling static ARM64 ikernel (upstream tiann/iDroid) ==="
./Engine/ikernel/build-ikernel.sh

echo "=== [4/6] Building upstream fwprep ==="
./Engine/fwprep/build-fwprep.sh

echo "=== [5/6] Building minimal Linux ARM64 kernel, initramfs & persistent ext4 RootFS ==="
./LinuxGuest/kernel/build-kernel.sh
./LinuxGuest/rootfs/build-rootfs.sh

echo "=== [6/6] Running project integrity & live QEMU ARM64 P2/P3 verification ==="
python3 tests/test_project_integrity.py
python3 tests/test_qemu_boot.py

echo "[PASS] Darwinarium Linux ARM64 build & verification pipeline succeeded."
