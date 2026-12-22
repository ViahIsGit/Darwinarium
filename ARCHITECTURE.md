# Darwinarium Architecture — 0.1.0-alpha (Nebula)

## 1. High-Level System Overview

Darwinarium is a native iOS application (`space.dksocial.darwinarium`, developed by DKLabs) that runs independent **iOS**, **macOS**, and **iPadOS** guest operating system instances on non-jailbroken ARM64 iPhones and iPads (primary target: **iPhone 16, Apple A18, 8 GB physical RAM, iOS 27.2.1**), prioritizing **no-JIT execution** with optional legitimate JIT acceleration when available.

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ iPhone 16 (Apple A18, iOS 27.2.1, Non-Jailbroken Sideloaded IPA)            │
│                                                                              │
│  ┌────────────────────────────────────────────────────────────────────────┐  │
│  │ DarwinariumApp (SwiftUI iOS 27 Liquid Glass)                           │  │
│  │  • LibraryView / InstanceConfigView / FirmwareManagerView              │  │
│  │  • GuestSessionView (Touch, Trackpad, Cursor, Modifier Bar, Ext. Disp) │  │
│  │  • MetalFramebufferView (MTKView + FramebufferPresenter.metal)         │  │
│  │  • AudioEngineOutput (AVAudioEngine PCM Ring Buffer)                   │  │
│  │  • DiagnosticsCenterView (Serial, ikernel Logs, Watchdog, Telemetry)   │  │
│  └──────────────────────────┬─────────────────────────────────────────────┘  │
│                             │ Swift / C ABI                                  │
│  ┌──────────────────────────▼─────────────────────────────────────────────┐  │
│  │ DarwinariumCore (Modular Engine + CDarwinariumBridge)                  │  │
│  │  • ExecutionBackend (Backend B active; Backend A feasibility model)    │  │
│  │  • MemoryBudgetValidator (os_proc_available_memory + Jetsam guardrails)│  │
│  │  • HostLinkProtocol ('IDFB'/'IDPW'/'IDCB'/'IDCP'/'IDAU'/'IDTC'/'IDPT') │  │
│  │  • FirmwareManager (IPSW Files import + Apple CDN HTTP Range + CRC32)  │  │
│  │  • InstanceStore (Isolated per-guest rootfs, data, snapshots, logs)    │  │
│  └──────────────────────────┬─────────────────────────────────────────────┘  │
│                             │ In-Process Library / VirtIO / Loopback         │
│  ┌──────────────────────────▼─────────────────────────────────────────────┐  │
│  │ Backend B: Embedded QEMU ARM64 (TCI No-JIT Default / Optional JIT)     │  │
│  │  • Machine: virt, gic-version=3, cpu=max,pauth=off (or pauth=impdef)   │  │
│  │  • VirtIO-Blk (Persistent per-instance ext4 rootfs & guest firmware)   │  │
│  │  • VirtIO-Net (User-mode SLIRP + hostfwd 27042/27043 -> HostLink)      │  │
│  │  • VirtIO-Serial / PL011 (Linux console + Darwinarium Guest Agent)     │  │
│  │  ┌──────────────────────────────────────────────────────────────────┐  │  │
│  │  │ Minimal Embedded Linux ARM64 (Headless, Invisible to User)       │  │  │
│  │  │  • Kernel >= 6.6 ARM64 (SECCOMP + BPF + MEMFD + FUTEX + VIRTIO)  │  │  │
│  │  │  • BusyBox minimal PID 1 /init + darwinarium-agent.sh            │  │  │
│  │  │  • Static ARM64 ikernel (tiann/iDroid) + fwprep                  │  │  │
│  │  │  ┌────────────────────────────────────────────────────────────┐  │  │  │
│  │  │  │ Real Guest OS Userspace (iOS 27.2.1 / macOS 27.2.1 / iPad) │  │  │  │
│  │  │  │  • /sbin/launchd -> backboardd/WindowServer -> SpringBoard │  │  │  │
│  │  │  │    or LoginWindow / Finder / Dock / Terminal               │  │  │  │
│  │  │  │  • Software Core Animation framebuffer -> HostLink :27042  │  │  │  │
│  │  │  │  • CoreAudio HAL plugin -> HostLink :27043                 │  │  │  │
│  │  │  └────────────────────────────────────────────────────────────┘  │  │  │
│  │  └──────────────────────────────────────────────────────────────────┘  │  │
│  └────────────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Backend Evaluation: Backend A vs Backend B

### 2.1 Backend A — Native Darwin (`ikernel` on Host iOS XNU)

We thoroughly evaluated adapting `ikernel` directly onto iOS 27 XNU within standard sideloaded app permissions:

| Dimension | Technical Reality on Non-Jailbroken iOS 27 | Verdict |
| :--- | :--- | :--- |
| **Virtual Memory & Executable Mapping** | `ikernel` maps a slide-0 rebased `dyld_shared_cache_arm64e` (~2.4–3.5 GB) and patches `TPIDRRO_EL0` reads and `svc #0x80` trampolines. iOS XNU enforces AMFI + Trusted Execution Monitor (TXM): unsigned/modified pages cannot receive `PROT_EXEC` without dynamic-codesigning/JIT privileges. | **Blocked without JIT/jailbreak** |
| **Mach-O Compatibility** | Although host and guest share ARM64/ARM64e ISA, guest macOS (`PLATFORM_MACOS`) and iOS (`PLATFORM_IOS`) system binaries expect private entitlements, platform binary flags (`CS_PLATFORM_BINARY`), and isolated dyld caches that conflict with the host process's own loaded shared cache. | **Blocked natively** |
| **Syscall Interception (`svc #0x80`)** | `ikernel` intercepts every guest Darwin syscall using Linux `seccomp(SECCOMP_RET_TRAP)`. XNU provides **no** userspace syscall filter (`seccomp` equivalent). Any unpatched `svc #0x80` hits host XNU directly, executing with host app sandbox credentials or crashing immediately. | **Hard Blocker** |
| **Multi-Process Guest Model (`fork`/`exec`)** | iOS/macOS boot requires `launchd` spawning 40–100+ isolated daemons (`backboardd`, `WindowServer`, `SpringBoard`, `Finder`, `cfprefsd`, etc.). iOS app sandbox strictly forbids `fork()` and `posix_spawn()`. Single-process emulation would require full userspace address-space virtualization and a custom multi-tasking interpreter. | **Hard Blocker** |
| **Mach IPC Virtualization** | `ikernel`'s shared-arena Mach IPC (`ipc.cpp`) is pure C++ logic and *could* run in-process, but without multi-process isolation or syscall interception, guest tasks cannot invoke it safely. | **Reusable inside VM only** |
| **ARM64 & ARM64e / PAC** | Apple A18 natively supports ARMv8.6+ and PAC, but host XNU controls PAC keys per process (`APIA`/`APIB`/`APDA`/`APDB`). Sideloaded apps cannot disable hardware PAC keys per guest mapping like Linux `prctl(PR_SET_PAC_ENABLED_KEYS)`. | **Blocked natively** |
| **Instruction Interpretation** | Executing guest ARM64 Mach-O via a userspace ARM64 interpreter (avoiding host `PROT_EXEC` and catching `svc #0x80` in software) is theoretically possible for single-binary execution, but still lacks `fork()`/multi-process address space separation unless an entire virtual MMU + OS kernel is written from scratch. | **Impractical vs Backend B** |

**Conclusion for Backend A**: Not viable for booting full multi-process iOS or macOS guests under stock iOS 27 sandbox rules. `DarwinariumCore` retains a `DarwinNativeBackend` diagnostic descriptor explaining these exact kernel checks so the UI and diagnostics remain transparent.

---

### 2.2 Backend B — Embedded Minimal Linux ARM64 (Primary Functional Backend)

Inspired by **UTM SE** (QEMU TCG Interpreter / Threaded TCI on non-jailbroken iOS) and **Lomirium** (DKLabs iOS ARM64 Linux integration), Backend B embeds:
1. **QEMU ARM64 (`aarch64-softmmu`)** compiled with **Threaded TCG Interpreter (TCI)** (`--enable-tcg-interpreter` / `--enable-tcg-threaded-interpreter`) as the default no-JIT engine, plus optional **TCG JIT** mode when `CS_DEBUGGED` / legitimate JIT entitlement is active.
2. **Minimal Headless Linux ARM64 Kernel (`>= 6.6`)**: Configured exclusively for `ikernel` (`CONFIG_SECCOMP=y`, `CONFIG_SECCOMP_FILTER=y`, `CONFIG_BPF=y`, `CONFIG_MEMFD_CREATE=y`, `CONFIG_SHMEM=y`, `CONFIG_TMPFS=y`, `CONFIG_FUTEX=y`, `CONFIG_EPOLL=y`, `CONFIG_INOTIFY_USER=y`, `CONFIG_VIRTIO_MMIO=y`, `CONFIG_VIRTIO_BLK=y`, `CONFIG_VIRTIO_NET=y`, `CONFIG_VIRTIO_CONSOLE=y`, `CONFIG_EXT4_FS=y`). Zero DRM/FB/X11/Wayland/desktop bloat.
3. **Minimal Persistent RootFS**: BusyBox static PID 1 `/init` + `darwinarium-agent.sh` + static ARM64 `ikernel` + static ARM64 `fwprep` + persistent VirtIO-Blk ext4 volume per guest instance.
4. **Invisible Linux Layer**: The user never sees a Linux desktop or login prompt (unless explicitly opening the Diagnostics Serial Console). `/init` mounts the guest instance disk, reports boot stages to `DarwinariumCore` over VirtIO-Serial, and automatically execs `ikernel --root /mnt/guest/root --panel-port 27042 ... /sbin/launchd`.

---

## 3. Memory Budget & Jetsam Safety (iPhone 16 — 8 GB Physical RAM)

On iOS, **8 GB of physical RAM is NOT available to a single app**:
- Without `com.apple.developer.kernel.increased-memory-limit`, iOS Jetsam typically terminates an iPhone 16 app around **~3.0–3.5 GB** footprint.
- With `increased-memory-limit` (when signed with an eligible profile) and `extended-virtual-addressing`, usable app memory rises to **~4.5–5.5 GB**, still leaving room for iOS itself, SpringBoard, Metal framebuffers, and QEMU overhead.
- `MemoryBudgetValidator` queries live `os_proc_available_memory()` at runtime before every launch and enforces safe RAM budgets:
  - **Recommended Default (No-JIT / Safe)**: `2048 MiB` guest VM RAM (leaves headroom for QEMU translation buffers, Metal textures, and host app).
  - **High-Memory Mode (Only when `os_proc_available_memory() >= 4.2 GiB`)**: `3072 MiB` – `4096 MiB`.
  - **Hard Safety Guard**: Refuses to start if requested VM RAM + `512 MiB` host safety reserve exceeds `os_proc_available_memory()`, offering an automatic one-tap clamp instead of silent Jetsam termination.

---

## 4. Graphics & Presentation Architecture

**Crucial Distinction (Phase 7)**:
1. **Framebuffer Presentation via Metal (Implemented in `0.1.0-alpha`)**:
   - Guest iOS/macOS Core Animation renders on the guest CPU (`CA_DISABLE_ASYNCHRONOUS=1`, software scanout) into `ikernel`'s framebuffer.
   - `ikernel` streams dirty RGBA8888 frames (`IDFB`), optional hardware cursor (`IDCB`/`IDCP`), and display color transform matrix (`IDCX`) over HostLink TCP `27042`.
   - `MetalFramebufferView` uploads each received frame directly into a persistent double-buffered `MTLTexture` (`MTLStorageModeShared` ring to eliminate extra intermediate copies) and presents via `FramebufferPresenter.metal` (`CAMetalLayer`) with hardware cursor compositing, Night Shift/True Tone 3x3 matrix support, FPS cap pacing, and dynamic resolution scaling.
2. **Real Guest GPU Acceleration (Roadmap / Future Investigation)**:
   - Upstream iDroid uses `reims-vgpu` → `metal2vulkan` → Android Vulkan (`AHardwareBuffer`).
   - Because iOS natively exposes **Metal** (not Vulkan), porting `gpu-host` to translate `reims-vgpu` command streams directly to host `MTLDevice`/`MTLCommandQueue` over VirtIO-vsock or shared memory (a **Metal-over-Metal** paravirtual bridge, avoiding MoltenVK double translation) is documented as the post-`0.1.0-alpha` Phase 7B research track.

---

## 5. Audio, Networking, Input & Persistence

- **Audio**: `HostLink` TCP `27043` streams `IDAU` header + 48 kHz stereo PCM (`Float32` on iPhone, `Int16` on iPad/Mac) directly into a lock-free ring buffer drained by `AVAudioEngine` (`AVAudioSourceNode`).
- **Networking**: QEMU VirtIO-Net SLIRP provides isolated NAT internet access inside the Linux VM, which `ikernel`'s `bsd_net.cpp` and `guest/dns` expose as `en0` to iOS/macOS guests without exposing host private network credentials.
- **Input**:
  - **macOS Mode (`MacBookAir10,1`)**: Touchscreen acts as a trackpad (`IDTP`/`IDPT`) with single-tap click, two-finger right-click, two-finger scroll (`IDCR`), tap-and-drag, pinch-to-zoom viewport pan, hardware cursor (`IDCB`/`IDCP`), Bluetooth/USB keyboard (`IDKB`/`IDKK`) & external mouse (`IDMR`), floating modifier bar (`⌘ ⌥ ⌃ ⇧ Esc Tab`), landscape & external display (`UIScreen`) support.
  - **iOS / iPadOS Mode (`iPhone14,7` / `iPad14,1`)**: Direct multitouch (`IDTC`), navigation edge swipes, virtual hardware buttons (`IDKY`: Home, Power, Volume Up/Down, Mute), Bluetooth keyboard, unencrypted `.ipa` staging into guest inbox.
- **Storage Isolation**: Every guest instance gets its own UUID directory under `Application Support/Darwinarium/Instances/<UUID>/` containing `config.json`, `disk.img` (persistent ext4), `firmware/`, `logs/`, and `last_frame.png`. Zero access to the host iPhone's personal data.
