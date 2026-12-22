#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds a reproducible minimal headless ARM64 Linux initramfs + persistent ext4 rootfs image
# containing static ARM64 BusyBox, upstream static ARM64 ikernel, and the P3 Mach-O test probe.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/artifacts/linux-arm64}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.build/rootfs-work}"
STAGE="$WORK_DIR/initramfs"
ALPINE_REPO="https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64"

mkdir -p "$OUT_DIR" "$WORK_DIR"
rm -rf "$STAGE"
mkdir -p "$STAGE"/{bin,sbin,etc,proc,sys,dev,tmp,run,mnt/guest,usr/local/bin,opt/darwinarium/test-root,lib/modules}

if [ ! -x "$OUT_DIR/ikernel" ]; then
  echo "[darwinarium] Building static ARM64 ikernel first..."
  "$ROOT_DIR/Engine/ikernel/build-ikernel.sh"
fi

if [ ! -f "$OUT_DIR/Image" ]; then
  echo "[darwinarium] Fetching minimal ARM64 Linux kernel first..."
  "$ROOT_DIR/LinuxGuest/kernel/build-kernel.sh"
fi

# Fetch static ARM64 BusyBox from Alpine v3.21
if [ ! -x "$WORK_DIR/busybox-aarch64" ]; then
  echo "[darwinarium] Resolving Alpine v3.21 aarch64 busybox-static..."
  curl -fsSL "$ALPINE_REPO/APKINDEX.tar.gz" -o "$WORK_DIR/APKINDEX.tar.gz"
  tar -xzf "$WORK_DIR/APKINDEX.tar.gz" -C "$WORK_DIR" APKINDEX
  BB_VER="$(awk '
    /^P:busybox-static$/ { found=1; next }
    found && /^V:/ { print substr($0, 3); exit }
    /^$/ { found=0 }
  ' "$WORK_DIR/APKINDEX")"
  curl -fsSL "$ALPINE_REPO/busybox-static-${BB_VER}.apk" -o "$WORK_DIR/busybox-static.apk"
  mkdir -p "$WORK_DIR/bb-extract"
  tar -xzf "$WORK_DIR/busybox-static.apk" -C "$WORK_DIR/bb-extract" bin/busybox.static
  cp -f "$WORK_DIR/bb-extract/bin/busybox.static" "$WORK_DIR/busybox-aarch64"
  chmod 755 "$WORK_DIR/busybox-aarch64"
fi

cp -f "$WORK_DIR/busybox-aarch64" "$STAGE/bin/busybox"
chmod 755 "$STAGE/bin/busybox"

# Create essential BusyBox applet symlinks
for app in sh ash mount umount mkdir mknod ls cat echo grep awk sed head tail find sleep sync poweroff reboot ip ifconfig route chmod chown cp mv rm ln uname ps kill insmod modprobe dmesg free df; do
  ln -sf /bin/busybox "$STAGE/bin/$app"
done

# Install static ARM64 ikernel and optional fwprep if built
cp -f "$OUT_DIR/ikernel" "$STAGE/usr/local/bin/ikernel"
chmod 755 "$STAGE/usr/local/bin/ikernel"
if [ -x "$OUT_DIR/fwprep" ]; then
  cp -f "$OUT_DIR/fwprep" "$STAGE/usr/local/bin/fwprep"
  chmod 755 "$STAGE/usr/local/bin/fwprep"
fi

# Copy and decompress minimal VirtIO & ext4 modules from kernel fetch if present
if [ -d "$OUT_DIR/modules" ]; then
  KVER_DIR="$(ls "$OUT_DIR/modules" | head -n1)"
  mkdir -p "$STAGE/lib/modules/$KVER_DIR"
  for mod in virtio virtio_ring virtio_mmio virtio_pci_modern_dev virtio_pci_legacy_dev virtio_pci virtio_blk failover net_failover virtio_net virtio_console crc16 crc32c_generic mbcache jbd2 ext4; do
    f="$(find "$OUT_DIR/modules/$KVER_DIR" -name "${mod}.ko*" 2>/dev/null | head -n 1 || true)"
    if [ -n "$f" ]; then
      case "$f" in
        *.ko.gz) gzip -dc "$f" > "$STAGE/lib/modules/$KVER_DIR/${mod}.ko" ;;
        *.ko.xz) xz -dc "$f" > "$STAGE/lib/modules/$KVER_DIR/${mod}.ko" ;;
        *)       cp -f "$f" "$STAGE/lib/modules/$KVER_DIR/${mod}.ko" ;;
      esac
    fi
  done
fi

# Install PID 1 init and supervisor agent
cp -f "$SCRIPT_DIR/init" "$STAGE/init"
cp -f "$SCRIPT_DIR/darwinarium-agent.sh" "$STAGE/usr/local/bin/darwinarium-agent.sh"
chmod 755 "$STAGE/init" "$STAGE/usr/local/bin/darwinarium-agent.sh"

# Minimal /etc files
cat > "$STAGE/etc/passwd" <<'EOF'
root:x:0:0:root:/root:/bin/sh
EOF
cat > "$STAGE/etc/group" <<'EOF'
root:x:0:
EOF
echo "darwinarium" > "$STAGE/etc/hostname"

# Build minimal ARM64 Mach-O test probe root for Checkpoint P3
python3 "$ROOT_DIR/Engine/guest-test/build_macho_probe.py" "$STAGE/opt/darwinarium/test-root"

# Pack compressed initramfs (cpio newc + gzip)
(cd "$STAGE" && find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "$OUT_DIR/initramfs.cpio.gz")

# Create a 64 MiB sparse persistent ext4 disk image template for VirtIO-Blk testing
DISK_IMG="$OUT_DIR/persistent-template.ext4"
rm -f "$DISK_IMG"
truncate -s 64M "$DISK_IMG"
mke2fs -q -t ext4 -L "DARWINARIUM" "$DISK_IMG"

echo "[darwinarium] Built minimal Linux ARM64 initramfs & persistent ext4 template:"
ls -lh "$OUT_DIR/initramfs.cpio.gz" "$DISK_IMG"
sha256sum "$OUT_DIR/initramfs.cpio.gz" "$DISK_IMG" > "$OUT_DIR/rootfs.sha256"
cat "$OUT_DIR/rootfs.sha256"
