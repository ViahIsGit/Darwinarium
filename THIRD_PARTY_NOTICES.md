# Third-Party Notices, Attributions & Trademark Compliance

## Trademark & Identity Compliance (`tiann/iDroid` TRADEMARKS.md)

Darwinarium (`space.dksocial.darwinarium`) is an independent port and derivative work by **DKLabs** based on **iDroid** (`https://github.com/tiann/iDroid`).

In strict compliance with `iDroid/TRADEMARKS.md` (GPL v3 §7(e) additional trademark term):
- Darwinarium uses its own distinct project name (**Darwinarium**, codename **Nebula**).
- Darwinarium uses its own Bundle Identifier (**`space.dksocial.darwinarium`**).
- Darwinarium uses its own original vector iconography and visual identity (OLED black + electric violet `#8B5CF6` Nebula aesthetic) and does **not** use the iDroid name as its product title or the iDroid Android-robot-with-apple logo.
- Darwinarium is not affiliated with, tested by, or endorsed by Apple Inc., Google LLC, the iDroid upstream maintainers, or the UTM team.
- Apple, iOS, iPadOS, macOS, iPhone, iPad, MacBook Air, Metal, and SwiftUI are trademarks of Apple Inc. Linux is a registered trademark of Linus Torvalds.

---

## Upstream Open-Source Projects & Licenses

1. **iDroid (`tiann/iDroid`)**
   - URL: `https://github.com/tiann/iDroid`
   - Audited Commit: `0c6b13050abe5eb0cad2e418b95ab617aea28206`
   - License: **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)**
   - Usage: `ikernel` XNU compatibility layer, `fwprep` firmware preparation engine, `HostLink` wire protocol specification, guest components, and device profile metadata.

2. **Lomirium / Zyrium (`ViahIsGit/Lomirium`)**
   - URL: `https://github.com/ViahIsGit/Lomirium`
   - Audited Commit: `65aece8c0fd9dfe2e763ab44c150f819dadfc13c`
   - License: **GNU General Public License v2.0 or later (`GPL-2.0-or-later`)**
   - Usage: Reference architecture for DKLabs iOS runtime integration, Liquid Glass SwiftUI theming, telemetry structures, and macOS GitHub Actions unsigned IPA packaging.

3. **UTM (`utmapp/UTM`)**
   - URL: `https://github.com/utmapp/UTM`
   - Audited Commit: `3d4b8d8cb1ce93a8b1a9610695c12487685f0c15`
   - License: **Apache License 2.0** (app) / **GPL-2.0** (QEMU)
   - Usage: Reference for non-jailbroken iOS QEMU ARM64 TCI (`--enable-tcg-interpreter` / `--enable-tcg-threaded-interpreter`) build flags and configuration patterns.

4. **QEMU (`qemu/qemu`)**
   - License: **GNU General Public License v2.0**
   - Usage: Embedded ARM64 virtual machine monitor (Backend B).

5. **Linux Kernel & BusyBox**
   - License: **GNU General Public License v2.0**
   - Usage: Minimal embedded headless ARM64 Linux kernel and PID 1 initramfs/rootfs runtime layer for `ikernel`.

---

## Firmware Notice

Darwinarium does **not** redistribute any proprietary Apple firmware, IPSW files, dyld shared caches, or copyrighted Apple OS binaries in its repository, source archive, or `.ipa` package. Users must supply or download compatible official firmware independently on their device.
