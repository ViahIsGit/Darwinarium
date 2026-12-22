#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Creates a clean, reproducible source ZIP of Darwinarium 0.1.0-alpha (Nebula)
# excluding proprietary Apple firmware, build caches, credentials, and temporary files.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/.build/release}"
ZIP_NAME="Darwinarium-0.1.0-alpha-source.zip"

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR/$ZIP_NAME" "$OUT_DIR/${ZIP_NAME}.sha256"

(
  cd "$(dirname "$ROOT_DIR")"
  zip -qry "$OUT_DIR/$ZIP_NAME" "$(basename "$ROOT_DIR")" \
    -x "*/.build/*" \
    -x "*/.git/*" \
    -x "*.ipsw" \
    -x "*.aea" \
    -x "*.dmg" \
    -x "*.p12" \
    -x "*.mobileprovision" \
    -x "*/__pycache__/*" \
    -x "*/.DS_Store"
)

(cd "$OUT_DIR" && sha256sum "$ZIP_NAME" > "${ZIP_NAME}.sha256")
echo "[darwinarium] Packaged clean project ZIP:"
ls -lh "$OUT_DIR/$ZIP_NAME"
cat "$OUT_DIR/${ZIP_NAME}.sha256"
