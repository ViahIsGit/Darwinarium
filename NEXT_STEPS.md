# Next Steps — Darwinarium Roadmap After 0.1.0-alpha (Nebula)

## Immediate (CI & macOS Compilation — Completing P1 & P10)
1. **Run `.github/workflows/build-ios.yml` on macOS (`macos-15` / `macos-26`)**:
   - Execute `swift test --package-path DarwinariumCore` to verify all XCTest suites on Darwin.
   - Verify `xcodebuild` compilation of `Darwinarium.xcodeproj` + `FramebufferPresenter.metal` and generate `Darwinarium-0.1.0-alpha-unsigned.ipa` + SHA-256 checksum.
2. **Cross-Compile & Link QEMU ARM64 TCI XCFramework for iOS**:
   - Run `Engine/qemu-ios/build-qemu-ios.sh tci` with iOS `glib`/`pixman`/`libslirp` prefixes (referencing `utmapp/UTM/scripts/build_dependencies.sh -p ios-tci`).
   - Expose `darwinarium_qemu_run_cmdline()` and VirtIO-Serial pipe callbacks in `QEMURunnerBridge.swift` with `-DDARWINARIUM_HAS_EMBEDDED_QEMU`.
   - Build `linux/arm64` static `fwprep` on the `ubuntu-24.04-arm` CI runner and bundle it into `initramfs.cpio.gz` alongside `ikernel`.

## Short-Term (Checkpoints P4 – P8 on Real Hardware / ARM64 Linux)
3. **End-to-End Firmware Preparation (P4)**:
   - Run `fwprep install` inside an ARM64 Linux VM with a user-supplied `iPhone14,7` (24B156) IPSW and `MacBookAir10,1` (26B131) IPSW to populate persistent VirtIO-Blk ext4 guest disks.
   - Stage Xcode-built upstream `guest/` binaries (`idroid-dns`, `iDroidAudio.driver`, `idroid-installd`, `mac-input`) into guest rootfs images.
4. **First Full Guest Boot & Framebuffer Validation (P5 – P8)**:
   - Boot `/sbin/launchd` inside QEMU ARM64 → connect `HostLinkClient` to TCP `27042`/`27043` → verify first real `IDFB` RGBA8888 frame rendered by `MetalFramebufferView` (P6).
   - Measure actual boot time, RSS memory usage, thermal curve, and FPS for iOS `SpringBoard` (P7) and macOS `WindowServer`/`LoginWindow`/`Finder` (P8) on an iPhone 16 under both No-JIT TCI and legitimate JIT modes.

## Medium-Term (Performance & Native Metal GPU Backend)
5. **Memory Footprint Optimization**:
   - Investigate VirtIO-FS / compressed EROFS read-only System volumes (inspired by `Lomirium`'s EROFS architecture) so multiple iOS/macOS instances share read-only blocks cleanly and minimize guest page cache bloat under iOS Jetsam.
6. **Native Metal Paravirtual GPU Backend (Replacing Android Vulkan)**:
   - Prototype a host-side Metal transport for `reims-vgpu` over VirtIO-vsock/shared-memory so guest `reims-graphics.bundle` dispatches directly to the iPhone 16 A18 `MTLDevice` without Vulkan/MoltenVK overhead.
