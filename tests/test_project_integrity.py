#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Validates Darwinarium project integrity, Xcode pbxproj references, Info.plist,
entitlements, TRADEMARKS.md compliance, and zero-proprietary-firmware guarantees."""

import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def check(cond: bool, msg: str) -> None:
    if not cond:
        sys.exit(f"[FAIL] {msg}")
    print(f"[OK] {msg}")


def main() -> None:
    # 1. Required deliverables present
    required_docs = [
        "README.md",
        "UPSTREAM.md",
        "ARCHITECTURE.md",
        "PROGRESS.md",
        "NEXT_STEPS.md",
        "KNOWN_ISSUES.md",
        "LICENSE",
        "THIRD_PARTY_NOTICES.md",
        "project.yml",
        "Darwinarium.xcodeproj/project.pbxproj",
        "Darwinarium.xcodeproj/xcshareddata/xcschemes/Darwinarium.xcscheme",
        ".github/workflows/build-ios.yml",
        ".github/workflows/test-linux-arm64.yml",
    ]
    for rel in required_docs:
        check((ROOT / rel).is_file(), f"Required file exists: {rel}")

    # 2. Info.plist & Entitlements validation
    info = plistlib.loads((ROOT / "DarwinariumApp/Info.plist").read_bytes())
    check(info.get("CFBundleDisplayName") == "Darwinarium", "CFBundleDisplayName == Darwinarium")
    check(info.get("CFBundleShortVersionString") == "0.1.0-alpha", "CFBundleShortVersionString == 0.1.0-alpha")
    check("arm64" in info.get("UIRequiredDeviceCapabilities", []), "Requires arm64 capability")
    check("metal" in info.get("UIRequiredDeviceCapabilities", []), "Requires metal capability")

    ent = plistlib.loads((ROOT / "DarwinariumApp/Darwinarium.entitlements").read_bytes())
    check(ent.get("com.apple.developer.kernel.increased-memory-limit") is True, "Requests increased-memory-limit entitlement")
    check(ent.get("com.apple.developer.kernel.extended-virtual-addressing") is True, "Requests extended-virtual-addressing entitlement")
    # Ensure no private/jailbreak entitlements leaked in
    forbidden_entitlements = [
        "com.apple.private.security.no-sandbox",
        "platform-application",
        "dynamic-codesigning",
    ]
    for fe in forbidden_entitlements:
        check(fe not in ent, f"No forbidden/jailbreak entitlement: {fe}")

    # 3. Xcode pbxproj integrity & Bundle ID
    pbx = (ROOT / "Darwinarium.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    check("PRODUCT_BUNDLE_IDENTIFIER = space.dksocial.darwinarium;" in pbx, "Bundle ID is space.dksocial.darwinarium")
    check("dev.idroid.panel" not in pbx, "TRADEMARKS.md: upstream package dev.idroid.panel not used in pbxproj")
    check("DarwinariumCore" in pbx, "Xcode project links DarwinariumCore Swift Package")

    # Verify every Swift & Metal file in DarwinariumApp is referenced in pbxproj
    for src in (ROOT / "DarwinariumApp").rglob("*"):
        if src.is_file() and src.suffix in {".swift", ".metal"}:
            rel = src.relative_to(ROOT).as_posix()
            check(rel in pbx, f"Source registered in pbxproj: {rel}")

    # 4. Asset catalog & Nebula icon
    icon = ROOT / "DarwinariumApp/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
    check(icon.is_file() and icon.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n", "Original Nebula 1024x1024 PNG AppIcon exists")

    # 5. Ensure no proprietary Apple firmware or private signing keys exist in repo
    forbidden_exts = {".ipsw", ".aea", ".dmg", ".p12", ".mobileprovision"}
    leaked = [p for p in ROOT.rglob("*") if ".build" not in p.parts and p.is_file() and p.suffix.lower() in forbidden_exts]
    check(len(leaked) == 0, "Zero proprietary firmware or private signing certificates in repository")

    # 6. Verify no WebView/HTML OS faking in SwiftUI sources
    for sw in (ROOT / "DarwinariumApp").rglob("*.swift"):
        txt = sw.read_text(encoding="utf-8")
        check("WKWebView" not in txt and "AVPlayer" not in txt, f"No HTML/WebView/video OS simulation in {sw.name}")

    print("[PASS] All Darwinarium project integrity & TRADEMARKS.md checks passed.")


if __name__ == "__main__":
    main()
