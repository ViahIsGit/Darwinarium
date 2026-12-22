#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Darwinarium In-VM Supervisor Agent
# Launches upstream ikernel against either:
#   - mode=probe : Minimal ARM64 Mach-O probe root (Checkpoint P3 self-test)
#   - mode=guest : Real user-installed iOS / macOS / iPadOS firmware root under /mnt/guest/root

MODE="${1:-guest}"
GUEST_OS="${2:-ios}"
GUEST_MODEL="${3:-iPhone14,7}"

echo "[darwinarium-agent] mode=$MODE os=$GUEST_OS model=$GUEST_MODEL"

if [ ! -x /usr/local/bin/ikernel ]; then
  echo "[DARWINARIUM:STAGE=FAILED] /usr/local/bin/ikernel missing!"
  poweroff -f
fi

if [ "$MODE" = "probe" ]; then
  echo "[DARWINARIUM:STAGE=IKERNEL]"
  echo "[darwinarium-agent] Running Checkpoint P3 verification: ikernel + minimal ARM64 Mach-O probe..."
  /usr/local/bin/ikernel \
    --root /opt/darwinarium/test-root \
    --panel-port 0 \
    --log load,trap \
    /usr/local/bin/darwinarium-probe
  RC=$?
  echo "[darwinarium-agent] ikernel probe exited with status=$RC"
  if [ "$RC" -eq 0 ]; then
    echo "[DARWINARIUM:STAGE=READY]"
  else
    echo "[DARWINARIUM:STAGE=FAILED] ikernel probe returned $RC"
  fi
  sync
  poweroff -f
  exit "$RC"
fi

# Production guest boot path
GUEST_ROOT="/mnt/guest/root"
if [ ! -x "$GUEST_ROOT/sbin/launchd" ]; then
  echo "[darwinarium-agent] Firmware root not yet installed at $GUEST_ROOT/sbin/launchd."
  echo "[darwinarium-agent] Waiting for firmware preparation (fwprep) or diagnostic console."
  echo "[DARWINARIUM:STAGE=IKERNEL]"
  exec /bin/sh
fi

echo "[DARWINARIUM:STAGE=IKERNEL]"
echo "[DARWINARIUM:STAGE=GUEST_LAUNCHD]"

# Software Core Animation framebuffer on HostLink TCP 27042 (audio on 27043)
/usr/local/bin/ikernel \
  --root "$GUEST_ROOT" \
  --panel-port 27042 \
  --refresh 30 \
  --guest-env CA_DISABLE_ASYNCHRONOUS=1 \
  /sbin/launchd

RC=$?
echo "[DARWINARIUM:STAGE=FAILED] guest launchd exited with code $RC"
exec /bin/sh
