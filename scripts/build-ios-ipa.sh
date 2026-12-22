#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Compiles Darwinarium for iOS ARM64 (no private certificates required) and packages
# Darwinarium-0.1.0-alpha-unsigned.ipa alongside its SHA-256 checksum.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "error: build-ios-ipa.sh must run on macOS with Xcode installed." >&2
  exit 1
fi

DERIVED="$ROOT_DIR/.build/xcode-derived-ios"
STAGING="$ROOT_DIR/.build/ipa-staging"
RELEASE="$ROOT_DIR/.build/release"
IPA_NAME="Darwinarium-0.1.0-alpha-unsigned.ipa"

rm -rf "$STAGING" "$RELEASE"
mkdir -p "$DERIVED" "$STAGING/Payload" "$RELEASE"

echo "[darwinarium] Regenerating Assets.xcassets and Darwinarium.xcodeproj..."
python3 scripts/generate-assets.py
python3 scripts/generate-xcodeproj.py

echo "[darwinarium] Building Darwinarium Release for generic/platform=iOS (unsigned)..."
xcodebuild build \
  -project Darwinarium.xcodeproj \
  -scheme Darwinarium \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""

APP_BUNDLE="$DERIVED/Build/Products/Release-iphoneos/Darwinarium.app"
test -d "$APP_BUNDLE"

# Embed verified minimal Linux ARM64 kernel + initramfs inside app bundle if built
if [ -f .build/artifacts/linux-arm64/Image ] && [ -f .build/artifacts/linux-arm64/initramfs.cpio.gz ]; then
  mkdir -p "$APP_BUNDLE/LinuxGuest"
  cp -f .build/artifacts/linux-arm64/Image "$APP_BUNDLE/LinuxGuest/Image"
  cp -f .build/artifacts/linux-arm64/initramfs.cpio.gz "$APP_BUNDLE/LinuxGuest/initramfs.cpio.gz"
fi

# Fetch & embed open-source QEMU ARM64 (Threaded TCI No-JIT + TCG JIT) frameworks
echo "[darwinarium] Staging embedded QEMU ARM64 (TCI + JIT) frameworks..."
./Engine/qemu-ios/fetch-utm-qemu-frameworks.sh
mkdir -p "$APP_BUNDLE/Frameworks"
cp -R .build/qemu-ios-frameworks/*.framework "$APP_BUNDLE/Frameworks/"

echo "[darwinarium] Verifying bundle metadata and embedded QEMU frameworks..."
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Info.plist")" = "space.dksocial.darwinarium"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Info.plist")" = "0.1.0-alpha"
test -f "$APP_BUNDLE/Frameworks/qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu"
test -f "$APP_BUNDLE/Frameworks/qemu-aarch64-softmmu-jit.framework/qemu-aarch64-softmmu-jit"
lipo -info "$APP_BUNDLE/Darwinarium"
ls -la "$APP_BUNDLE/Frameworks/"

cp -R "$APP_BUNDLE" "$STAGING/Payload/Darwinarium.app"
(cd "$STAGING" && zip -qry "$RELEASE/$IPA_NAME" Payload)
(cd "$RELEASE" && shasum -a 256 "$IPA_NAME" > "${IPA_NAME}.sha256")

ls -lh "$RELEASE/$IPA_NAME"
cat "$RELEASE/${IPA_NAME}.sha256"
