# Known Issues & Documented Limitations — Darwinarium 0.1.0-alpha (Nebula)

1. **No macOS/Xcode Toolchain on Current Linux Build VM**:
   - This development environment runs Ubuntu 24.04 x86_64. Therefore, `swift test`, `xcodebuild`, Metal shader offline compilation, and `.ipa` archive generation (`Darwinarium-0.1.0-alpha-unsigned.ipa`) cannot execute locally here and must be executed on a macOS runner via `.github/workflows/build-ios.yml` or a local Mac with Xcode 16+/26+.
   - All C11 bridge code, `Info.plist`, entitlements, `Darwinarium.xcodeproj`, Linux ARM64 kernel, minimal RootFS, `ikernel`, `fwprep`, and QEMU ARM64 P2/P3 tests have been verified natively on Linux.

2. **Embedded QEMU ARM64 TCI XCFramework Linking**:
   - `QEMURunnerBridge.swift` guards the in-process C entrypoint behind `#if DARWINARIUM_HAS_EMBEDDED_QEMU`.
   - Until QEMU `9.2.0` (`aarch64-softmmu`, `--enable-tcg-interpreter`) and its iOS dependency prefix (`glib`, `pixman`, `libslirp`) are cross-compiled on macOS via `Engine/qemu-ios/build-qemu-ios.sh` (or UTM's `build_dependencies.sh -p ios-tci`) and linked as an XCFramework, launching a VM inside the iOS app cleanly reports the missing embedded QEMU library in Diagnostics instead of hanging or faking output.

3. **No-JIT (QEMU TCI) Performance Reality**:
   - Running full iOS 27.2.1 (`SpringBoard`) or macOS 27.2.1 (`WindowServer` + `Finder`) inside a software ARM64 CPU interpreter (QEMU TCI without JIT) on an iPhone 16 will incur significant CPU overhead compared to native execution or JIT-enabled execution.
   - Darwinarium makes **zero claims of native speed** without real on-device benchmarks. Lower default resolutions (`585×1266` for iOS, `1280×800` or `960×600` for macOS) and 30 FPS caps are enabled by default to conserve CPU and thermal headroom.

4. **iPhone 16 8 GB Physical RAM vs iOS Jetsam Limits**:
   - iOS never exposes the full 8 GB physical RAM to a single sideloaded app. Without an Apple-signed `increased-memory-limit` entitlement (free Apple IDs often strip it during sideloading), Jetsam limits apps to roughly ~3.0–3.5 GB.
   - Running full macOS 27.2.1 (`MacBookAir10,1`) with large dyld shared caches (~2.4–3.5 GB) plus QEMU guest memory may exceed Jetsam limits on free-signed sideloads unless `os_proc_available_memory()` provides sufficient headroom or memory-mapped/swap-backed guest configurations are tuned.

5. **Software Guest Rendering vs Hardware Metal GPU Acceleration**:
   - In `0.1.0-alpha`, **Metal is used strictly for presenting the guest framebuffer** (`FramebufferPresenter.metal`) with low copy overhead. Guest Core Animation renders on the guest CPU (`CA_DISABLE_ASYNCHRONOUS=1`).
   - Upstream iDroid's hardware GPU stack (`reims-vgpu` + `metal2vulkan` + `AHardwareBuffer`) depends on Android Vulkan. A native Metal-over-Metal paravirtual backend is planned as a future research phase.

6. **Proprietary Apple Firmware Not Included**:
   - Checkpoints P5 (`launchd`), P6 (first real OS frame), P7 (`SpringBoard`), and P8 (macOS Desktop) require the user to supply or download the ~11–25 GB official Apple IPSW (`iPhone14,7` 24B156, `iPad14,1` 24B156, or `MacBookAir10,1` 26B131) on target hardware with 50–65 GB free storage.
