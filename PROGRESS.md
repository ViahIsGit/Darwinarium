# Checkpoint Progress & Verification Evidence — Darwinarium 0.1.0-alpha (Nebula)

> **Policy**: No checkpoint is marked **Verified** without concrete, reproducible execution evidence. Validation results are strictly separated by execution environment (`Linux ARM64 / QEMU`, `iOS Simulator`, `macOS / Xcode`, `Physical iPhone 16`).

---

## Checkpoint Matrix (P0 – P10)

| Checkpoint | Description | Linux ARM64 / QEMU | macOS / Xcode | iOS Simulator | Physical iPhone 16 | Overall Status |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **P0** | Full upstream audit (`iDroid`, `Lomirium`, `UTM`) + compatibility matrix | **Verified** | N/A | N/A | N/A | **DONE** |
| **P1** | Compilable iOS SwiftUI + Metal + `DarwinariumCore` Xcode project | **Verified (C ABI + pbxproj + plist)** | **Verified LIVE on macOS CI (`51070528204`)** | Pending Simulator UI test | Pending sideload | **DONE (macOS `xcodebuild` + `swift test` PASS)** |
| **P2** | Minimal Linux ARM64 booting (kernel, PID 1 init, seccomp/BPF, VirtIO-Blk ext4, VirtIO-Net) | **Verified LIVE in `qemu-system-aarch64`** | Packaged into `Darwinarium.app/LinuxGuest/` | Pending macOS | Pending iPhone 16 | **VERIFIED ON LINUX ARM64 / QEMU; PENDING IN-APP QEMU XCFRAMEWORK LINK** |
| **P3** | Upstream static ARM64 `ikernel` executing a real minimal ARM64 Mach-O guest program | **Verified LIVE inside QEMU Linux ARM64** | N/A (runs inside Linux VM) | Pending | Pending iPhone 16 | **VERIFIED ON LINUX ARM64 / QEMU** |
| **P4** | Real firmware preparation (`fwprep` build, tests, IPSW/CDN manager) | **Verified (`fwprep` compiled + unit tests pass; no Apple IPSW bundled)** | **Verified (`FirmwareManager` tests PASS)** | Pending | Pending user-supplied IPSW | **TOOLING VERIFIED; FULL 11–25 GB IPSW RUN REQUIRES USER FIRMWARE** |
| **P5** | Guest `/sbin/launchd` boot | Pending user-supplied iOS/macOS IPSW | Pending | Pending | Pending | **READY FOR FIRMWARE INPUT** |
| **P6** | First real guest framebuffer (`IDFB` -> Metal `MTKView`) | Wire protocol & C decoder verified | **`default.metallib` compiled in Xcode** | Pending | Pending | **PROTOCOL & METAL SHADER VERIFIED; LIVE FRAME PENDING P5** |
| **P7** | Functional iOS `SpringBoard` | Pending P5–P6 with `iPhone14,7` 24B156 IPSW | Pending | Pending | Pending | **NOT YET REACHED** |
| **P8** | Functional macOS Desktop (`WindowServer`, `LoginWindow`, `Finder`, `Dock`) | Pending P5–P6 with `MacBookAir10,1` 26B131 IPSW | Pending | Pending | Pending | **NOT YET REACHED** |
| **P9** | Controls (trackpad/modifiers/multitouch), VirtIO-Net, `AVAudioEngine`, persistence | Core code, VirtIO-Net & ext4 persistence verified in QEMU; C PCM ring & input codecs verified | **Verified (`DarwinariumCoreTests` PASS)** | Pending | Pending | **IMPLEMENTED; END-TO-END GUEST VERIFICATION PENDING P7/P8** |
| **P10** | Optimization & unsigned IPA generation (`Darwinarium-0.1.0-alpha-unsigned.ipa`) | Source ZIP + SHA-256 generated | **Verified LIVE (`Darwinarium-0.1.0-alpha-unsigned.ipa`, 13 MiB, SHA-256 `d889b187...`)** | N/A | Ready to sideload | **UNSIGNED IPA GENERATED & VERIFIED** |

---

## Concrete Evidence Recorded (Current Environment: Ubuntu 24.04 x86_64 DevBox)

1. **Upstream Commits Audited (P0)**:
   - `tiann/iDroid`: `0c6b13050abe5eb0cad2e418b95ab617aea28206`
   - `ViahIsGit/Lomirium`: `65aece8c0fd9dfe2e763ab44c150f819dadfc13c`
   - `utmapp/UTM`: `3d4b8d8cb1ce93a8b1a9610695c12487685f0c15`
2. **Static ARM64 `ikernel` Cross-Compilation**:
   - Built via `aarch64-linux-gnu-g++ 13.3.0` + CMake + Ninja (`54/54` targets, 0 errors).
   - Output: `.build/artifacts/linux-arm64/ikernel` (`3.0 MiB`, statically linked ELF64 ARM aarch64).
3. **`CDarwinariumBridge` C11 Unit Tests**:
   - Compiled with `clang -std=c11 -Wall -Wextra -Werror` and executed `./.build/test_c_bridge`.
   - Verified HostLink `IDFB`/`IDCP`/`IDAU` decoders, `IDTC`/`IDTP`/`IDPT`/`IDMR`/`IDCR`/`IDKK`/`IDKY`/`IDCU` encoders, iOS Jetsam RAM budget clamping, QEMU ARM64 cmdline generation, boot-stage transitions, and PCM ring buffer wraparound.
4. **Live QEMU ARM64 Boot & Upstream `ikernel` Mach-O Execution (P2 + P3)**:
   - Kernel: Alpine Linux `6.12.120-0-virt` ARM64 (`9.3 MiB`) with `CONFIG_SECCOMP=y`, `CONFIG_SECCOMP_FILTER=y`, `CONFIG_BPF=y`, `CONFIG_MEMFD_CREATE=y`.
   - Initramfs: `2.5 MiB` compressed (`BusyBox` static + `ikernel` static + decompressed VirtIO/ext4 modules + `darwinarium-agent.sh` + P3 Mach-O test root).
   - Live serial evidence from `python3 tests/test_qemu_boot.py`:
     - `[DARWINARIUM:STAGE=LINUX_INIT]`
     - `virtio_blk virtio1: [vda] 131072 512-byte logical blocks (67.1 MB/64.0 MiB)`
     - `VirtIO-Net eth0 configured (10.0.2.15/24 via 10.0.2.2)`
     - `Mounted persistent VirtIO-Blk /dev/vda -> /mnt/guest`
     - `[DARWINARIUM:STAGE=IKERNEL]`
     - `commpage caps 0x2776f0387027fa8 ncpu 2 mem 1015504896`
     - `[407] getpid(0, 0, 0, 0) = 0x64`
     - `[DARWINARIUM:P3:OK] ikernel trapped Darwin ARM64 svc #0x80 (getpid + write + exit)`
     - `ikernel: pid 100 (/usr/local/bin/darwinarium-probe) exits, status 0`
     - `[DARWINARIUM:STAGE=READY]`
5. **Upstream `fwprep` Compilation & Go Unit Tests (P4 Tooling)**:
   - Built `.build/artifacts/host/fwprep` (`8.9 MiB`, Go 1.26 + cgo LZFSE + patched `go-apfs`).
   - Passed `TestDeviceIdentity`, `TestBuildMacRegistry`, `TestMacOS`, and `TestLocalIPSW` (`ok idroid/tools/fwprep 0.058s`).
