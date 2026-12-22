#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""End-to-end automated QEMU ARM64 verification for Checkpoints P2 and P3:
  - P2: Boots minimal embedded Linux ARM64 kernel + initramfs + VirtIO-Blk ext4 + VirtIO-Net + Seccomp
  - P3: Runs upstream static ARM64 ikernel against minimal ARM64 Mach-O probe and verifies
        Darwin svc #0x80 getpid() == 0x64 (PID 100), write() banner, and clean exit(0).
"""

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ARTIFACTS = ROOT / ".build/artifacts/linux-arm64"


def main() -> None:
    kernel = ARTIFACTS / "Image"
    initrd = ARTIFACTS / "initramfs.cpio.gz"
    disk = ARTIFACTS / "persistent-template.ext4"

    for p in (kernel, initrd, disk):
        if not p.is_file():
            sys.exit(f"[FAIL] Missing artifact: {p} (run ./LinuxGuest/rootfs/build-rootfs.sh first)")

    cmd = [
        "qemu-system-aarch64",
        "-machine", "virt,gic-version=3",
        "-cpu", "max,pauth=off",
        "-smp", "2",
        "-m", "1024",
        "-nographic",
        "-kernel", str(kernel),
        "-initrd", str(initrd),
        "-drive", f"if=none,file={disk},format=raw,id=hd0",
        "-device", "virtio-blk-device,drive=hd0",
        "-netdev", "user,id=net0",
        "-device", "virtio-net-device,netdev=net0",
        "-append", "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init darwinarium.mode=probe",
    ]

    print("[darwinarium] Launching QEMU ARM64 P2/P3 verification...")
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=90)
    output = proc.stdout + "\n" + proc.stderr

    log_path = ROOT / ".build/p2-p3-qemu-verification.log"
    log_path.write_text(output, encoding="utf-8")

    expectations = [
        ("[DARWINARIUM:STAGE=LINUX_INIT]", "P2: Minimal Linux ARM64 PID 1 init started"),
        ("Mounted persistent VirtIO-Blk /dev/vda -> /mnt/guest", "P2: VirtIO-Blk ext4 persistent disk mounted"),
        ("VirtIO-Net eth0 configured", "P2: VirtIO-Net networking initialized"),
        ("Seccomp:", "P2: Linux seccomp available"),
        ("[DARWINARIUM:STAGE=IKERNEL]", "P3: Upstream static ARM64 ikernel launched"),
        ("commpage caps", "P3: ikernel installed Darwin commpage"),
        ("getpid(0, 0, 0, 0) = 0x64", "P3: ikernel trapped Darwin svc #0x80 getpid() == 100"),
        ("[DARWINARIUM:P3:OK] ikernel trapped Darwin ARM64 svc #0x80 (getpid + write + exit)", "P3: Darwin Mach-O guest write() output verified"),
        ("ikernel: pid 100 (/usr/local/bin/darwinarium-probe) exits, status 0", "P3: Darwin Mach-O guest exited cleanly with status 0"),
        ("[DARWINARIUM:STAGE=READY]", "P2+P3: Agent reported READY"),
    ]

    failed = False
    for needle, label in expectations:
        if needle in output:
            print(f"[OK]   {label}")
        else:
            print(f"[FAIL] {label} (missing: {needle!r})")
            failed = True

    if failed:
        print(f"Full QEMU serial log saved at {log_path}")
        sys.exit(1)

    print(f"[PASS] Checkpoints P2 and P3 verified live on QEMU ARM64 (log: {log_path}).")


if __name__ == "__main__":
    main()
