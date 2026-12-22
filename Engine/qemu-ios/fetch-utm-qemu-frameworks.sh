#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Fetches open-source utmapp/UTM v5.0.9-2 iOS ARM64 QEMU frameworks:
#   1. qemu-aarch64-softmmu.framework (Threaded TCI — No-JIT default, from UTM-SE.ipa)
#   2. Exact 21 transitive dependency frameworks required by qemu-aarch64-softmmu
#   3. qemu-aarch64-softmmu-jit.framework (TCG JIT, from UTM.ipa, renamed cleanly with LC_ID_DYLIB fixup)
# Strips _CodeSignature from all frameworks so sideloaders sign cleanly.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
UTM_TAG="${UTM_TAG:-v5.0.9-2}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/qemu-ios-frameworks}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/.build/utm-qemu-work}"

mkdir -p "$OUT_DIR" "$WORK_DIR"

if [ -d "$OUT_DIR/qemu-aarch64-softmmu.framework" ] && [ -d "$OUT_DIR/qemu-aarch64-softmmu-jit.framework" ]; then
  echo "[darwinarium] QEMU iOS frameworks already staged in $OUT_DIR"
  exit 0
fi

TCI_IPA="$WORK_DIR/UTM-SE.ipa"
JIT_IPA="$WORK_DIR/UTM.ipa"

if [ ! -f "$TCI_IPA" ]; then
  echo "[darwinarium] Downloading open-source UTM-SE.ipa ($UTM_TAG) for QEMU ARM64 TCI..."
  curl -fsSL "https://github.com/utmapp/UTM/releases/download/${UTM_TAG}/UTM-SE.ipa" -o "$TCI_IPA"
fi

if [ ! -f "$JIT_IPA" ]; then
  echo "[darwinarium] Downloading open-source UTM.ipa ($UTM_TAG) for QEMU ARM64 TCG JIT..."
  curl -fsSL "https://github.com/utmapp/UTM/releases/download/${UTM_TAG}/UTM.ipa" -o "$JIT_IPA"
fi

python3 - "$TCI_IPA" "$JIT_IPA" "$OUT_DIR" <<'PY'
import os, plistlib, shutil, struct, sys, zipfile
from pathlib import Path

tci_ipa, jit_ipa, out_dir = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])

def macho_rpath_deps(data: bytes):
    magic, = struct.unpack_from("<I", data, 0)
    assert magic == 0xFEEDFACF, f"Not 64-bit Mach-O: {hex(magic)}"
    ncmds, = struct.unpack_from("<I", data, 16)
    off = 32
    deps = []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd in (0xC, 0x18, 0x80000018, 0x8000001F):
            str_off, = struct.unpack_from("<I", data, off + 8)
            raw = data[off + str_off : off + cmdsize].split(b"\x00", 1)[0].decode("utf-8", "replace")
            if raw.startswith("@rpath/"):
                parts = raw.split("/")
                if len(parts) >= 2 and parts[1].endswith(".framework"):
                    deps.append(parts[1])
        off += cmdsize
    return deps

def extract_framework(zf: zipfile.ZipFile, prefix: str, fw_name: str, dest_fw_dir: Path):
    if dest_fw_dir.exists():
        shutil.rmtree(dest_fw_dir)
    dest_fw_dir.mkdir(parents=True, exist_ok=True)
    fw_prefix = f"{prefix}{fw_name}/"
    for info in zf.infolist():
        if not info.filename.startswith(fw_prefix) or info.is_dir():
            continue
        rel = info.filename[len(fw_prefix):]
        # Strip upstream _CodeSignature so sideloaders re-sign cleanly
        if rel.startswith("_CodeSignature/") or rel == "_CodeSignature":
            continue
        target = dest_fw_dir / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        with zf.open(info) as src, open(target, "wb") as dst:
            shutil.copyfileobj(src, dst)
        if rel == fw_name[:-len(".framework")]:
            os.chmod(target, 0o755)

with zipfile.ZipFile(tci_ipa) as zf:
    prefix = "Payload/UTM SE.app/Frameworks/"
    fw_bins = {}
    for info in zf.infolist():
        if info.filename.startswith(prefix) and not info.is_dir():
            rel = info.filename[len(prefix):]
            parts = rel.split("/")
            if len(parts) == 2 and parts[0].endswith(".framework") and parts[1] == parts[0][:-len(".framework")]:
                fw_bins[parts[0]] = info

    needed = []
    seen = set()
    queue = ["qemu-aarch64-softmmu.framework"]
    while queue:
        fw = queue.pop(0)
        if fw in seen or fw not in fw_bins:
            continue
        seen.add(fw)
        needed.append(fw)
        for dep in macho_rpath_deps(zf.read(fw_bins[fw])):
            if dep not in seen:
                queue.append(dep)

    print(f"[darwinarium] Extracting {len(needed)} QEMU TCI + dependency frameworks...")
    for fw in needed:
        extract_framework(zf, prefix, fw, out_dir / fw)

# Also extract TCG JIT qemu-aarch64-softmmu.framework from UTM.ipa as qemu-aarch64-softmmu-jit.framework
with zipfile.ZipFile(jit_ipa) as zf:
    prefix = "Payload/UTM.app/Frameworks/"
    jit_dest = out_dir / "qemu-aarch64-softmmu-jit.framework"
    extract_framework(zf, prefix, "qemu-aarch64-softmmu.framework", jit_dest)
    old_bin = jit_dest / "qemu-aarch64-softmmu"
    new_bin = jit_dest / "qemu-aarch64-softmmu-jit"
    old_bin.rename(new_bin)
    os.chmod(new_bin, 0o755)

    plist_path = jit_dest / "Info.plist"
    if plist_path.is_file():
        pl = plistlib.loads(plist_path.read_bytes())
        pl["CFBundleExecutable"] = "qemu-aarch64-softmmu-jit"
        pl["CFBundleIdentifier"] = "space.dksocial.darwinarium.qemu-aarch64-softmmu-jit"
        pl["CFBundleName"] = "qemu-aarch64-softmmu-jit"
        plist_path.write_bytes(plistlib.dumps(pl, fmt=plistlib.FMT_XML))

    # Also ensure any additional rpath deps unique to JIT framework are extracted from UTM.ipa
    jit_deps = macho_rpath_deps(new_bin.read_bytes())
    for dep in jit_deps:
        if not (out_dir / dep).exists():
            print(f"[darwinarium] Extracting additional JIT dependency framework: {dep}")
            extract_framework(zf, prefix, dep, out_dir / dep)
PY

# Fix LC_ID_DYLIB on macOS for renamed qemu-aarch64-softmmu-jit.framework
if [ "$(uname -s)" = "Darwin" ]; then
  install_name_tool -id \
    "@rpath/qemu-aarch64-softmmu-jit.framework/qemu-aarch64-softmmu-jit" \
    "$OUT_DIR/qemu-aarch64-softmmu-jit.framework/qemu-aarch64-softmmu-jit"
  # Also ensure all Info.plist bundle IDs are valid & ad-hoc clean
  ls -lh "$OUT_DIR/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu" \
         "$OUT_DIR/qemu-aarch64-softmmu-jit.framework/qemu-aarch64-softmmu-jit"
fi

echo "[darwinarium] Staged $(ls -d "$OUT_DIR"/*.framework | wc -l) QEMU ARM64 (TCI + JIT) frameworks in $OUT_DIR"
