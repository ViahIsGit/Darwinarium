# Darwinarium `0.1.0-alpha` (Nebula)

**Developer**: DKLabs  
**Bundle ID**: `space.dksocial.darwinarium`  
**Target Device**: iPhone 16 (Apple A18, 8 GB RAM, iOS 27.2.1, ARM64, non-jailbroken sideloaded IPA)  
**License**: GNU General Public License v3.0 or later (`GPL-3.0-or-later`)

Darwinarium is an independent iOS port based on [`tiann/iDroid`](https://github.com/tiann/iDroid) (with iOS integration references from [`ViahIsGit/Lomirium`](https://github.com/ViahIsGit/Lomirium) and [`utmapp/UTM`](https://github.com/utmapp/UTM)) designed to run independent **iOS**, **macOS**, and **iPadOS** guest operating systems inside a native iOS 27 SwiftUI + Metal application without jailbreak and with **No-JIT priority** (optional legitimate JIT when available).

---

## Architecture Highlights

- **Backend B (Active Functional Engine)**: Embeds QEMU ARM64 (Threaded TCG Interpreter / No-JIT default, optional TCG JIT) booting an invisible, headless minimal Linux ARM64 layer (`SECCOMP`, `BPF`, `memfd_create`, `VirtIO-Blk`, `VirtIO-Net`, `VirtIO-Serial`) that runs the unmodified upstream static ARM64 `ikernel` binary.
- **Backend A (Darwin Native)**: Formally audited and documented in [`ARCHITECTURE.md`](ARCHITECTURE.md) and [`UPSTREAM.md`](UPSTREAM.md) — blocked on non-jailbroken stock iOS 27 due to missing `seccomp`, sandbox `fork()` prohibition, and AMFI/TXM code-signature enforcement on slide-0 rewritten dyld shared caches.
- **Native iOS 27 Liquid Glass UI**: Pure OLED black backdrop, `#8B5CF6` Nebula violet accents, adaptive Light & Dark modes, persistent per-instance storage isolation, floating Liquid Glass session menu, macOS trackpad/cursor/modifier bar (`⌘ ⌥ ⌃ ⇧ Esc Tab`), external monitor support, iOS multitouch & virtual hardware buttons.
- **Metal Framebuffer Presentation + `AVAudioEngine`**: Presents real `HostLink` (`IDFB`/`IDCB`/`IDCP`/`IDCX`) frames via double-buffered `MTLTexture` (`FramebufferPresenter.metal`) and streams `IDAU` PCM audio through a lock-safe C ring buffer into `AVAudioEngine`.
- **Native Firmware Manager**: Imports `.ipsw` from the iOS Files app or probes official Apple CDN Range downloads with CRC32 verification and low-memory checkpoints. **Zero proprietary Apple firmware is included in this repository, source ZIP, or IPA.**
- **Diagnostics Center**: Full boot logs, interactive Linux serial console, `ikernel` logs, boot-stall watchdog (never leaves the user stuck on an infinite loading screen), real telemetry, and TXT/ZIP export.

---

## Repository Layout

| Path | Description |
| :--- | :--- |
| `DarwinariumCore/` | Modular Swift Package (`DarwinariumCore` + `CDarwinariumBridge` C11 ABI) |
| `DarwinariumApp/` | Native iOS 27 SwiftUI + Metal + `AVAudioEngine` application & Nebula `Assets.xcassets` |
| `Darwinarium.xcodeproj/` | Deterministic reproducible Xcode project (`project.yml` also included for XcodeGen) |
| `Engine/ikernel/` | Cross-compilation CMake toolchain & build script for upstream static ARM64 `ikernel` |
| `Engine/fwprep/` | Build script for upstream Go+cgo `fwprep` |
| `Engine/guest-test/` | Zero-Apple-code ARM64 Mach-O P3 probe generator (`svc #0x80` `getpid` + `write` + `exit`) |
| `Engine/qemu-ios/` | QEMU ARM64 TCI (No-JIT) / optional JIT iOS cross-compilation script |
| `LinuxGuest/` | Minimal headless Linux ARM64 kernel config/builder, PID 1 `/init`, supervisor agent & RootFS builder |
| `.github/workflows/` | GitHub Actions CI for Linux ARM64 verification and macOS unsigned IPA (`Darwinarium-0.1.0-alpha-unsigned.ipa`) |
| `tests/` | C11 bridge unit tests, project integrity/trademark validator, and live QEMU ARM64 P2/P3 test |

---

## Building & Verification

### 1. Build & Verify Linux ARM64 Engine + P2/P3 Checkpoints (on Linux)
```bash
./scripts/build-all-linux.sh
```
This compiles `CDarwinariumBridge` (`-Wall -Wextra -Werror`) and runs its C unit tests, cross-compiles upstream static ARM64 `ikernel`, builds `fwprep`, constructs the minimal Linux ARM64 kernel + initramfs + persistent ext4 image, validates project/trademark integrity, and boots QEMU ARM64 end-to-end to execute the real ARM64 Mach-O probe under `ikernel`.

### 2. Build Unsigned iOS IPA (on macOS with Xcode 16+/26+ or via GitHub Actions)
```bash
swift test --package-path DarwinariumCore
./scripts/build-ios-ipa.sh
```
Produces `.build/release/Darwinarium-0.1.0-alpha-unsigned.ipa` and `.build/release/Darwinarium-0.1.0-alpha-unsigned.ipa.sha256` without requiring private signing certificates. Sideload using AltStore, SideStore, or Sideloadly.

### 3. Package Clean Source Archive
```bash
./scripts/package-project.sh
```

---

## Documentation Index

- [`UPSTREAM.md`](UPSTREAM.md) — Phase 1 upstream audit, exact commit hashes, and Linux/Android/Darwin compatibility matrix
- [`ARCHITECTURE.md`](ARCHITECTURE.md) — Backend A vs Backend B engineering analysis, Jetsam RAM guardrails, Metal presentation vs GPU roadmap
- [`PROGRESS.md`](PROGRESS.md) — Evidence-backed Checkpoint P0–P10 status matrix by environment
- [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) — Honest technical limitations and current blockers
- [`NEXT_STEPS.md`](NEXT_STEPS.md) — Actionable next milestones for macOS CI & physical iPhone 16 validation
- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) — Upstream attributions, GPL-3.0-or-later compliance, and `TRADEMARKS.md` separation
