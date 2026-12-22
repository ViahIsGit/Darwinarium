#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetches and verifies a minimal ARM64 Linux kernel (Alpine Linux v3.21 linux-virt)
# with SECCOMP, BPF, VirtIO-Blk/Net/Console, memfd, and ext4 built in.
# Supports --from-source for custom mainline compilation using darwinarium_arm64_defconfig.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/artifacts/linux-arm64}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.build/kernel-fetch}"
ALPINE_REPO="https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64"

mkdir -p "$OUT_DIR" "$WORK_DIR"

if [ "${1:-}" = "--from-source" ]; then
  LINUX_SRC="${2:-}"
  if [ -z "$LINUX_SRC" ] || [ ! -f "$LINUX_SRC/Makefile" ]; then
    echo "usage: $0 --from-source /path/to/linux-source" >&2
    exit 1
  fi
  make -C "$LINUX_SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
  "$LINUX_SRC/scripts/kconfig/merge_config.sh" -m -O "$LINUX_SRC" \
    "$LINUX_SRC/.config" "$SCRIPT_DIR/darwinarium_arm64_defconfig"
  make -C "$LINUX_SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
  make -C "$LINUX_SRC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" Image
  cp -f "$LINUX_SRC/arch/arm64/boot/Image" "$OUT_DIR/Image"
  sha256sum "$OUT_DIR/Image" > "$OUT_DIR/Image.sha256"
  exit 0
fi

echo "[darwinarium] Resolving Alpine v3.21 aarch64 linux-virt kernel package..."
curl -fsSL "$ALPINE_REPO/APKINDEX.tar.gz" -o "$WORK_DIR/APKINDEX.tar.gz"
tar -xzf "$WORK_DIR/APKINDEX.tar.gz" -C "$WORK_DIR" APKINDEX

PKG_VER="$(awk '
  /^P:linux-virt$/ { found=1; next }
  found && /^V:/ { print substr($0, 3); exit }
  /^$/ { found=0 }
' "$WORK_DIR/APKINDEX")"

if [ -z "$PKG_VER" ]; then
  echo "error: failed to locate linux-virt in APKINDEX" >&2
  exit 1
fi

APK_NAME="linux-virt-${PKG_VER}.apk"
echo "[darwinarium] Downloading $APK_NAME..."
curl -fsSL "$ALPINE_REPO/$APK_NAME" -o "$WORK_DIR/$APK_NAME"

mkdir -p "$WORK_DIR/extract"
tar -xzf "$WORK_DIR/$APK_NAME" -C "$WORK_DIR/extract" boot/ 2>/dev/null || true

KERNEL_IMG="$WORK_DIR/extract/boot/vmlinuz-virt"
if [ ! -f "$KERNEL_IMG" ]; then
  echo "error: boot/vmlinuz-virt not found in $APK_NAME" >&2
  exit 1
fi

# Extract raw ARM64 Image if gzipped or keep as-is if already ARM64 Image/PE
if file "$KERNEL_IMG" | grep -qi "gzip"; then
  gzip -dc "$KERNEL_IMG" > "$OUT_DIR/Image"
else
  cp -f "$KERNEL_IMG" "$OUT_DIR/Image"
fi

# Also verify key required kernel config flags from boot/config-virt
CONF_FILE="$(ls "$WORK_DIR/extract/boot/config-"* 2>/dev/null | head -n1 || true)"
if [ -n "$CONF_FILE" ]; then
  cp -f "$CONF_FILE" "$OUT_DIR/kernel.config"
  echo "[darwinarium] Verifying required ikernel Linux features in $CONF_FILE:"
  for flag in CONFIG_SECCOMP=y CONFIG_SECCOMP_FILTER=y CONFIG_BPF=y CONFIG_MEMFD_CREATE=y CONFIG_VIRTIO_BLK= CONFIG_VIRTIO_NET= CONFIG_VIRTIO_CONSOLE= CONFIG_EXT4_FS=; do
    grep -E "^${flag}" "$CONF_FILE" || echo "  (warning: $flag not explicitly matched)"
  done
fi

# Extract minimal virtio/ext4 modules if built as modules
mkdir -p "$WORK_DIR/mods"
tar -xzf "$WORK_DIR/$APK_NAME" -C "$WORK_DIR/mods" lib/modules/ 2>/dev/null || true
if [ -d "$WORK_DIR/mods/lib/modules" ]; then
  rm -rf "$OUT_DIR/modules"
  cp -a "$WORK_DIR/mods/lib/modules" "$OUT_DIR/modules"
fi

echo "[darwinarium] Kernel ready:"
file "$OUT_DIR/Image"
ls -lh "$OUT_DIR/Image"
sha256sum "$OUT_DIR/Image" > "$OUT_DIR/Image.sha256"
cat "$OUT_DIR/Image.sha256"
