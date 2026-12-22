#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generates a minimal, self-contained ARM64 Darwin Mach-O test root (MH_EXECUTE + MH_DYLINKER)
for Checkpoint P3 verification under upstream tiann/iDroid ikernel.

The generated ARM64 Mach-O dylinker executes genuine Darwin ARM64 system calls (`svc #0x80`):
  1. BSD SYS_getpid (x16 = 20)
  2. BSD SYS_write  (x16 = 4)  -> writes verification banner to stdout (fd 1)
  3. BSD SYS_exit   (x16 = 1)  -> exits cleanly with code 0

Zero proprietary Apple binaries are used or required.
"""

import os
import stat
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64_ALL = 0
MH_EXECUTE = 2
MH_DYLINKER = 7
LC_SEGMENT_64 = 0x19
LC_UNIXTHREAD = 0x5
ARM_THREAD_STATE64 = 6
ARM_THREAD_STATE64_COUNT = 68  # 34 * 2 uint32s (272 bytes)
PAGE_SIZE = 0x4000  # 16 KiB Apple ARM64 page size


def assemble_arm64_payload(message: bytes) -> bytes:
    """Assembles ARM64 instructions using aarch64-linux-gnu-as that invoke Darwin svc #0x80."""
    # Emit clean ARM64 assembly:
    #   mov x16, #20         // Darwin SYS_getpid
    #   svc #0x80
    #   mov x19, x0          // save guest pid (expected 100)
    #   mov x0, #1           // fd = stdout
    #   adr x1, msg          // buf = &msg
    #   mov x2, #<len>       // count = len(msg)
    #   mov x16, #4          // Darwin SYS_write
    #   svc #0x80
    #   mov x0, #0           // exit status = 0
    #   mov x16, #1          // Darwin SYS_exit
    #   svc #0x80
    #   brk #0
    # msg: .ascii "..."
    asm_src = f"""
    .text
    .global _start
    .p2align 2
_start:
    mov x16, #20
    svc #0x80
    mov x19, x0
    mov x0, #1
    adr x1, msg
    mov x2, #{len(message)}
    mov x16, #4
    svc #0x80
    mov x0, #0
    mov x16, #1
    svc #0x80
    brk #0
    .p2align 2
msg:
    .byte {", ".join(str(b) for b in message)}
"""
    with tempfile.TemporaryDirectory() as td:
        s_path = Path(td) / "probe.S"
        o_path = Path(td) / "probe.o"
        b_path = Path(td) / "probe.bin"
        s_path.write_text(asm_src, encoding="utf-8")
        subprocess.run(["aarch64-linux-gnu-as", "-o", str(o_path), str(s_path)], check=True)
        subprocess.run(["aarch64-linux-gnu-objcopy", "-O", "binary", "-j", ".text", str(o_path), str(b_path)], check=True)
        return b_path.read_bytes()


def build_macho64(filetype: int, vmaddr: int, code: bytes, include_unixthread: bool) -> bytes:
    code_offset = 0x1000
    assert code_offset + len(code) <= PAGE_SIZE

    seg_cmd = struct.pack(
        "<II16sQQQQIIII",
        LC_SEGMENT_64,
        72,  # cmdsize (no sections needed for minimal loader)
        b"__TEXT\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
        vmaddr,
        PAGE_SIZE,
        0,
        PAGE_SIZE,
        7,  # maxprot: RWX
        5,  # initprot: RX
        0,  # nsects
        0,  # flags
    )

    load_cmds = bytearray(seg_cmd)
    ncmds = 1

    if include_unixthread:
        # ARM_THREAD_STATE64: x0..x28 (29*8=232), fp (8), lr (8), sp (8), pc (8), cpsr (4), pad (4) = 272 bytes
        state = bytearray(272)
        entry_pc = vmaddr + code_offset
        struct.pack_into("<Q", state, 256, entry_pc)  # pc
        ut_hdr = struct.pack(
            "<IIII",
            LC_UNIXTHREAD,
            16 + len(state),
            ARM_THREAD_STATE64,
            ARM_THREAD_STATE64_COUNT,
        )
        load_cmds += ut_hdr + state
        ncmds += 1

    mach_hdr = struct.pack(
        "<IIIIIIII",
        MH_MAGIC_64,
        CPU_TYPE_ARM64,
        CPU_SUBTYPE_ARM64_ALL,
        filetype,
        ncmds,
        len(load_cmds),
        0,  # flags
        0,  # reserved
    )

    image = bytearray(PAGE_SIZE)
    image[0 : len(mach_hdr)] = mach_hdr
    image[len(mach_hdr) : len(mach_hdr) + len(load_cmds)] = load_cmds
    image[code_offset : code_offset + len(code)] = code
    return bytes(image)


def build_synthetic_dyld_cache() -> bytes:
    """Builds a minimal 16 KiB synthetic dyld_v1 header with one read-only mapping at 0x180000000.
    Contains zero proprietary code; exists solely to satisfy ikernel's shared-cache map step for P3."""
    buf = bytearray(PAGE_SIZE)
    buf[0:16] = b"dyld_v1  arm64e\x00"
    struct.pack_into("<II", buf, 0x10, 0x200, 1)  # mappingOffset=0x200, mappingCount=1
    buf[0x58:0x68] = b"DARWINARIUM-P3\x00\x01"     # synthetic UUID
    struct.pack_into("<Q", buf, 0xE8, PAGE_SIZE)  # sharedRegionSize
    # One 32-byte mapping: addr=0x180000000, size=0x4000, file_off=0, max_prot=1 (R), init_prot=1 (R)
    struct.pack_into("<QQQII", buf, 0x200, 0x180000000, PAGE_SIZE, 0, 1, 1)
    return bytes(buf)


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit("usage: build_macho_probe.py OUTPUT_TEST_ROOT")
    root = Path(sys.argv[1])
    (root / "usr/lib").mkdir(parents=True, exist_ok=True)
    (root / "usr/local/bin").mkdir(parents=True, exist_ok=True)
    (root / "tmp").mkdir(parents=True, exist_ok=True)
    (root / "private/var/tmp").mkdir(parents=True, exist_ok=True)
    cache_dir = root / "System/Cryptexes/OS/System/Library/Caches/com.apple.dyld"
    cache_dir.mkdir(parents=True, exist_ok=True)

    msg = b"[DARWINARIUM:P3:OK] ikernel trapped Darwin ARM64 svc #0x80 (getpid + write + exit)\n"
    code = assemble_arm64_payload(msg)

    # dyld is linked at vmaddr 0 (slid by ikernel's map_dylinker)
    dyld_bytes = build_macho64(MH_DYLINKER, vmaddr=0x0, code=code, include_unixthread=True)
    # executable linked at standard 0x100000000 (4 GiB)
    exe_bytes = build_macho64(MH_EXECUTE, vmaddr=0x100000000, code=code, include_unixthread=True)
    cache_bytes = build_synthetic_dyld_cache()

    dyld_path = root / "usr/lib/dyld"
    exe_path = root / "usr/local/bin/darwinarium-probe"
    cache_path = cache_dir / "dyld_shared_cache_arm64e"
    dyld_path.write_bytes(dyld_bytes)
    exe_path.write_bytes(exe_bytes)
    cache_path.write_bytes(cache_bytes)
    os.chmod(dyld_path, 0o755)
    os.chmod(exe_path, 0o755)
    print(f"[darwinarium] Generated minimal ARM64 Mach-O P3 probe root at {root}")
    print(f"  dyld:  {dyld_path} ({len(dyld_bytes)} bytes)")
    print(f"  probe: {exe_path} ({len(exe_bytes)} bytes)")
    print(f"  cache: {cache_path} ({len(cache_bytes)} bytes)")


if __name__ == "__main__":
    main()
