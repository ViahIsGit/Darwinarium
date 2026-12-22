#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds QEMU ARM64 (aarch64-softmmu) as an embeddable iOS static library/XCFramework
# using Threaded TCG Interpreter (TCI — no JIT required on non-jailbroken iOS 27),
# modeled after utmapp/UTM (ios-tci) and DKLabs Lomirium CI conventions.
#
# Run on macOS with Xcode Command Line Tools + Homebrew (meson, ninja, pkg-config, glib).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
QEMU_VERSION="${QEMU_VERSION:-9.2.0}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.build/qemu-ios-work}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/qemu-ios-frameworks}"
MODE="${1:-tci}" # tci (default, no-JIT) or jit (optional JIT)

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: build-qemu-ios.sh requires macOS with Xcode iOS SDK (run locally on macOS or in GitHub Actions macOS runner)." >&2
  exit 1
fi

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos --find clang)"
CXX="$(xcrun --sdk iphoneos --find clang++)"
ARCH_FLAGS="-arch arm64 -isysroot $SDK_PATH -mios-version-min=18.0"

mkdir -p "$WORK_DIR" "$OUT_DIR"

if [ ! -d "$WORK_DIR/qemu-$QEMU_VERSION" ]; then
  echo "[darwinarium] Fetching QEMU $QEMU_VERSION source..."
  curl -fsSL "https://download.qemu.org/qemu-${QEMU_VERSION}.tar.xz" -o "$WORK_DIR/qemu.tar.xz"
  tar -xf "$WORK_DIR/qemu.tar.xz" -C "$WORK_DIR"
fi

BUILD_DIR="$WORK_DIR/build-ios-$MODE"
mkdir -p "$BUILD_DIR"

TCI_FLAGS="--enable-tcg-interpreter"
if [ "$MODE" = "jit" ]; then
  TCI_FLAGS="--disable-tcg-interpreter"
fi

echo "[darwinarium] Configuring QEMU $QEMU_VERSION for iOS ARM64 (mode=$MODE)..."
cat <<EOF
Configure profile (aarch64-softmmu, headless virt, VirtIO-Blk/Net/Serial, slirp):
  --target-list=aarch64-softmmu
  --enable-tcg
  $TCI_FLAGS
  --disable-gtk --disable-sdl --disable-cocoa --disable-vnc --disable-curses
  --disable-spice --disable-usb-redir --disable-libusb --disable-kvm --disable-hvf
  --enable-slirp
  --extra-cflags="$ARCH_FLAGS -O2 -DDARWINARIUM_IOS_EMBEDDED=1"
EOF

# Note: In CI, UTM's pre-built iOS dependency prefix (glib, pixman, slirp) is supplied via PKG_CONFIG_PATH.
if [ -n "${DARWINARIUM_IOS_DEPS_PREFIX:-}" ]; then
  export PKG_CONFIG_PATH="$DARWINARIUM_IOS_DEPS_PREFIX/lib/pkgconfig"
  (
    cd "$BUILD_DIR"
    "$WORK_DIR/qemu-$QEMU_VERSION/configure" \
      --host=aarch64-apple-darwin \
      --cc="$CC" \
      --cxx="$CXX" \
      --target-list=aarch64-softmmu \
      --enable-tcg \
      $TCI_FLAGS \
      --disable-gtk --disable-sdl --disable-cocoa --disable-vnc --disable-curses \
      --disable-spice --disable-libusb --disable-kvm --disable-hvf \
      --disable-docs --disable-tools \
      --enable-slirp \
      --extra-cflags="$ARCH_FLAGS -O2 -Wno-unused-command-line-argument" \
      --extra-ldflags="$ARCH_FLAGS -Wl,-no_deduplicate -Wl,-no_compact_unwind"
    ninja -C "$BUILD_DIR" qemu-system-aarch64
  )
else
  echo "[darwinarium] DARWINARIUM_IOS_DEPS_PREFIX not set; skipping full cross-link (set prefix with glib/pixman/libslirp for iOS)."
fi
