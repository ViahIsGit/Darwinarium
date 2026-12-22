# Upstream Audit & Compatibility Matrix — Darwinarium 0.1.0-alpha (Nebula)

> **Project**: Darwinarium (`space.dksocial.darwinarium`)  
> **Developer**: DKLabs  
> **Version**: `0.1.0-alpha` (Codename: **Nebula**)  
> **License**: GNU General Public License v3.0 or later (`GPL-3.0-or-later`), preserving upstream terms and trademark boundaries per `TRADEMARKS.md`.

---

## 1. Audited Upstream Revisions

| Repository | URL | Exact Commit Audited | Commit Date | License | Role in Darwinarium |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **tiann/iDroid** | `https://github.com/tiann/iDroid` | `0c6b13050abe5eb0cad2e418b95ab617aea28206` | 2026-12-22 19:58:51 +0800 | GPL-3.0-or-later (+ GPL §7(e) trademark term) | Core XNU compatibility kernel (`ikernel`), firmware preparer (`fwprep`), guest daemons, HostLink display/audio/input protocol |
| **ViahIsGit/Lomirium** | `https://github.com/ViahIsGit/Lomirium` | `65aece8c0fd9dfe2e763ab44c150f819dadfc13c` | 2026-12-21 21:46:30 +0000 | GPL-2.0-or-later | DKLabs iOS integration reference (SwiftUI Liquid Glass design language, iOS telemetry, C-ABI bridge, unsigned IPA GitHub Actions pipeline) |
| **utmapp/UTM** | `https://github.com/utmapp/UTM` | `3d4b8d8cb1ce93a8b1a9610695c12487685f0c15` | 2026-11-18 01:02:51 -0800 | Apache-2.0 / GPL-2.0 (QEMU) | Reference for non-jailbroken iOS QEMU ARM64 TCI (`--enable-tcg-interpreter` / `--enable-tcg-threaded-interpreter`) without mandatory JIT |

---

## 2. Detailed Component Audit of `tiann/iDroid`

### 2.1 `kernel/` (`ikernel` — Static C++20 ARM64 Binary)

`ikernel` is a self-contained static C++20 + ARM64 assembly (`entry.S`) executable that implements an XNU userspace kernel personality on top of a Linux ARM64 kernel (`>= 5.13` with PAuth control, or `>= 4.19` without PAuth). Critically, `Dockerfile` proves that `ikernel` builds cleanly with GCC/Clang directly for **standard Linux ARM64** (glibc/musl static), with almost zero mandatory Android-only runtime APIs!

#### Key Files Audited:
- **`kernel/trap.cpp` & `kernel/signals.cpp` & `kernel/entry.S`**:
  - Traps guest `svc #0x80` instructions via Linux `seccomp(SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_TSYNC)` using a cBPF filter checking `seccomp_data.instruction_pointer` against `[vm::kGuestLo, vm::guest_hi())` → `SECCOMP_RET_TRAP` (`SIGSYS`).
  - Rewrites hot `svc #0x80` call sites in `libsystem_kernel` and `dyld` into direct userspace trampolines (`idroid_fast_svc_entry` in `entry.S`) to bypass `SIGSYS` overhead on >99% of calls.
  - Uses Linux `ucontext_t` (`uc_mcontext.pc`, `regs[]`, `pstate`), `sigaltstack`, `TPIDR_EL0` (`ThreadHost*`), and `x18` (guest TSD).
  - **Linux-specific dependencies**: `<linux/seccomp.h>`, `<linux/filter.h>`, `prctl(PR_SET_NO_NEW_PRIVS)`, `SYS_seccomp`, `rt_sigreturn`, `ucontext_t` ARM64 layout.
- **`kernel/loader.cpp`**:
  - Maps dyld shared cache subcaches, `dyld`, and Mach-O executables into `[kGuestLo, guest_hi())`.
  - Uses Linux `SYS_memfd_create("ikernel-tsd", MFD_CLOEXEC)` to group TSD patch pages into executable shared mappings (with fallback to per-page patching when executable memfd is unavailable).
  - Parses `/proc/self/maps` (`maps_reader.h`) and inspects `/memfd:ikernel-tsd`.
- **`kernel/vm.cpp` & `kernel/shm.cpp` & `kernel/memobj.cpp`**:
  - Manages guest virtual address bitmap (`g_bits`), shared memory arena (`SYS_memfd_create("ikernel-shared")`), cross-process locks and futexes (`SYS_futex` with `FUTEX_WAIT`/`FUTEX_WAKE`/`FUTEX_WAIT_PRIVATE`/`FUTEX_WAKE_PRIVATE`).
  - Uses `mremap`, `madvise`, `mmap(MAP_FIXED)`.
- **`kernel/ipc.cpp` & `kernel/fileport.cpp` & `kernel/kevent.cpp`**:
  - Implements Mach ports, port sets, MIG dispatch, OOL descriptors in the shared memory arena.
  - `fileport.cpp` transfers open file descriptions across processes using `AF_UNIX` `SOCK_SEQPACKET` + `SCM_RIGHTS` and `pidfd_open`/`pidfd_getfd` (with automatic fallback to Unix socket relay when `pidfd` is unavailable).
  - `kevent.cpp` bridges Darwin `kqueue`/`kevent` onto Linux `epoll` (`<sys/epoll.h>`) and `eventfd` (`<sys/eventfd.h>`).
- **`kernel/proc.cpp` & `kernel/threads.cpp`**:
  - Maps each iOS/macOS guest process 1:1 to a Linux process via `fork()`.
  - Uses `SYS_gettid`, `SYS_tgkill`, `SYS_futex`, `prctl`, `/proc` inspection, `sysinfo`, `sched_setaffinity`.
- **`kernel/hostlink.h` & `kernel/hostlink.cpp`**:
  - Clean, platform-neutral little-endian binary wire protocol over TCP (`127.0.0.1:27042` panel, `127.0.0.1:27043` audio) or Unix domain sockets (`--panel-socket`, `--audio-socket`):
    - **Server → Client (16-byte header)**: `IDFB` (RGBA8888 framebuffer), `IDPW` (power/refresh/brightness), `IDCB`/`IDCP` (hardware cursor image & position), `IDCX` (3x3 linear RGB display color matrix), `IDSR` (sensor rates), `IDKL`/`IDGL`/`IDGC`/`IDGE`/`IDGV` (LEDs/rumble), `IDTS` (clock sync).
    - **Client → Server (20..80 bytes)**: `IDTC` (multitouch), `IDTP` (relative trackpad), `IDPT` (absolute/relative pointer), `IDMR` (mouse report), `IDCR` (scroll wheel), `IDKB`/`IDMD`/`IDGD` (device attach/detach), `IDKK` (HID keyboard key), `IDKY` (phone hardware buttons), `IDSN`/`IDDM`/`IDCM` (sensors/motion), `IDCU`/`IDCO`/`IDNP` (feature opt-ins).
    - **Audio stream (`27043`)**: `IDAU` (sample rate, channels, bits per sample: 16-bit signed PCM or 32-bit IEEE float PCM) followed by interleaved PCM frames.
  - **Android-specific auxiliary sockets** (all optional): `--battery-socket`, `--torch-socket`, `--wifi-socket`, `--bluetooth-socket`, `--gpu` (uses `SO_PEERCRED`). On plain Linux ARM64 without Android app sockets, `ikernel` boots cleanly using `--panel-port 27042`!
- **`kernel/path.cpp` & `kernel/bsd_*.cpp`**:
  - Uses Linux-specific syscalls: `SYS_getdents64`, `SYS_renameat2` (`RENAME_EXCHANGE`, `RENAME_NOREPLACE`), optional `SYS_openat2` (`RESOLVE_NO_SYMLINKS`), `<sys/inotify.h>`, `<linux/rtnetlink.h>`, `<sys/xattr.h>`.
  - Only ONE Android header appears anywhere in `kernel/`: `#include <android/api-level.h>` (guarded/used only on `__ANDROID__` in `pidfd.h`/Android checks).
- **`kernel/isa_compat.cpp` & `kernel/pacga.cpp`**:
  - Uses `process_vm_readv` and `SIGILL` handler to emulate missing ARMv8.3 instructions (`pacga`, `fjcvtzs`, etc.) when running on CPUs lacking PAuth/RCpc.

### 2.2 `tools/fwprep/` (Go + cgo for LZFSE & zlib)

- Completely portable Go toolchain (`macos.go`, `install.go`, `cache.go`, `registry.go`, `data.go`, `launchd.go`, `aea/`, `hfs.go`, `udif.go`).
- Already contains platform-specific files (`macapps_darwin.go` / `macapps_linux.go`, `parent_linux.go` / `parent_other.go`, `pacga_linux_arm64.go` / `pacga_other.go`).
- Supports `iPhone14,7` (iOS 27.2.1 / 24B156), `iPad14,1` (iPadOS 27.2.1 / 24B156), and `MacBookAir10,1` (macOS 27.2.1 / 26B131) out of the box!
- Uses `with-apfs.sh` to patch `github.com/blacktop/go-apfs` cleanly in a temporary module copy.

### 2.3 `guest/` (Mach-O Guest Daemons & Drivers)

- `guest/audio`: CoreAudio HAL plugin (`iDroidAudio.driver`) writing PCM to `/dev/idroid-audio` and volume to `/dev/idroid-volume`. Built with Xcode iOS/macOS SDK.
- `guest/dns`: `idroid-dns` daemon for `Network.framework` DNS resolution.
- `guest/installer`: `idroid-installd` (unencrypted `.ipa` installer, orientation sync, quick actions) & `adhoc_sign.h` (also included by `kernel/codesign_der.h`).
- `guest/panel/mac-input.c`: Aqua agent for macOS Unicode text input, menu bar bounds, clipboard sync.
- `guest/camera`, `guest/airplay`, `guest/carplay`, `guest/location`, `guest/gamepad`, `guest/maps`, `guest/share`, `guest/clipboard`: Optional guest daemons targeting Android bridge sockets (adaptable over HostLink/VirtIO).

### 2.4 `gpu/` (`reims-vgpu` + `metal2vulkan` + `gpu-host`)

- Runs guest Metal (`reims-graphics.bundle`) → `ikernel` (`kernel/gpu.cpp`) → `gpu-host` → `libreims_vgpu.so` → `metal2vulkan` → Android Vulkan + `AHardwareBuffer` → SurfaceFlinger.
- **Hard Android/Vulkan coupling**: `AHardwareBuffer`, Android `SurfaceFlinger`, Vulkan 1.3+ driver (`Turnip`/`PanVK`/Adreno), `libadrenotools`.
- **iOS Strategy**: Initially use Core Animation software renderer (built-in to upstream `ikernel`, zero GPU dependency) presented via Metal (`MTKView` / `CAMetalLayer`) in Darwinarium. Future phase: investigate a native **Metal paravirtual backend** (`reims-vgpu` → VirtIO-GPU/vsock → iOS host `MTLDevice`) eliminating Vulkan completely.

### 2.5 `fw/`

- `fw/isa_census.py`: Pure Python 3 script scanning `dyld_shared_cache_arm64e*` executable mappings for ARMv8.1–v8.4 instructions (`LSE`, `LDAPR`, `PAuth`, `pacga`, `fjcvtzs`, `mrs tpidrro_el0`, `svc #0x80`). 100% portable.

### 2.6 `app/` (Android Java/JNI Panel)

- 100% Android-specific (`Activity`, `SurfaceView`, `AudioTrack`, `BatteryManager`, `WifiNetworkSpecifier`, `BluetoothGatt`, `MotionSensors`). Replaced entirely in Darwinarium by our native iOS 27 SwiftUI + Metal + `AVAudioEngine` + `DarwinariumCore` application.

---

## 3. Compatibility Matrix: Linux ARM64 vs Android ARM64 vs Darwin (Non-Jailbroken iOS 27)

| Component / Subsystem | Linux ARM64 (Standalone / Inside VM) | Android ARM64 (Upstream iDroid) | Darwin / Non-Jailbroken iOS 27 (Native App Sandbox) | Classification |
| :--- | :--- | :--- | :--- | :--- |
| **`ikernel` Core (`trap.cpp`, `bsd_*.cpp`, `mach.cpp`, `mig.cpp`, `ipc.cpp`)** | Native (100% supported via static ARM64 binary) | Native (NDK static binary) | **Blocked**: requires `seccomp(SECCOMP_RET_TRAP)`, `fork()`, `memfd_create`, `SYS_futex`, arbitrary `MAP_FIXED` + RWX/RX code patching | **Dependent on Emulation (Linux ARM64 VM)** |
| **`kernel/entry.S` & `signals.cpp` (SIGSYS / Fast-SVC / TPIDR_EL0)** | Native (`seccomp` BPF + `msr tpidr_el0`) | Native | **Incompatible**: iOS XNU has no `seccomp`, denies `fork()`, forbids unsigned executable mapping / dynamic code rewriting without JIT entitlement (`CS_EXECSEG_ALLOW_UNSIGNED` / `TXM`), and reserves `TPIDRRO_EL0` | **Incompatible on Native iOS → Runs unmodified in Embedded Linux ARM64** |
| **`kernel/vm.cpp` & `loader.cpp` (Mach-O & dyld shared cache mapping)** | Native (`mmap`, `mremap`, `memfd_create`) | Native | **Incompatible**: iOS enforces code-signature validation (AMFI/TXM) on all executable `mmap` pages; guest iOS/macOS shared cache pages rewritten at slide 0 fail host signature checks | **Incompatible on Native iOS → Runs unmodified in Embedded Linux ARM64** |
| **`kernel/proc.cpp` (1:1 guest-to-host process model)** | Native (`fork()`, `waitpid()`, `/proc`) | Native | **Incompatible**: iOS app sandbox strictly forbids `fork()`/`execve()` (`EPERM` / Sandbox kill) | **Incompatible on Native iOS → Runs unmodified in Embedded Linux ARM64** |
| **`kernel/kevent.cpp` & `fileport.cpp`** | Native (`epoll`, `eventfd`, `pidfd_getfd`, `SCM_RIGHTS`) | Native | Requires full rewrite to `kqueue` + Mach ports if native, but works natively inside Linux ARM64 VM | **Reusable (in Linux VM)** |
| **`kernel/hostlink.h/.cpp` (Wire Protocol `IDFB`/`IDAU`/`IDTC`/`IDTP`/`IDPT`/`IDKK`)** | Native (TCP `27042`/`27043` or Unix sockets) | Native (Unix sockets) | **100% Reusable**: Darwinarium implements a native C + Swift HostLink client connecting over VirtIO-Net / QEMU hostfwd TCP directly to `ikernel` | **Reusable** |
| **`tools/fwprep` (AEA/APFS/UDIF/Cache Rebase/Registry/Data/Launchd)** | Native (Go + cgo ARM64/x86_64) | Native (`libfwprep.so`) | **Adaptable**: Core IPSW Range downloader + ZIP64 + CRC32 reimplemented natively in Swift (`FirmwareManager.swift`); full `fwprep` binary runs inside the Linux ARM64 VM (or compiled as Go static lib) | **Adaptable** |
| **`guest/` (Audio, DNS, Installer, Mac Aqua Input Agent)** | Stored in guest rootfs, executed by `ikernel` | Same | **Reusable**: Built with Xcode iOS/macOS SDK in CI and staged into guest rootfs | **Reusable** |
| **`fw/isa_census.py`** | Native Python 3 | Host tool | Native macOS/Linux Python 3 tool | **Reusable** |
| **`gpu/` (`reims-vgpu` + `metal2vulkan` + `AHardwareBuffer`)** | Software rendering fallback (`CA_DISABLE_ASYNCHRONOUS=1`); Vulkan requires host GPU | Android Vulkan + `AHardwareBuffer` | **Incompatible (Vulkan/AHardwareBuffer)**: iOS has no native Vulkan or `AHardwareBuffer`; replaced initially by software rendering + Metal framebuffer presentation, later by native Metal paravirtual backend | **Incompatible (Phase 1) / Adaptable to Metal (Future)** |
| **`app/` (Android Java/JNI UI)** | N/A | Native Android | **Incompatible**: Replaced cleanly by Darwinarium SwiftUI (iOS 27 Liquid Glass) + Metal + `AVAudioEngine` + `DarwinariumCore` | **Replaced** |

---

## 4. Key Architectural Finding (Driving Phase 2)

Because non-jailbroken iOS 27 enforces:
1. **No `fork()` / `posix_spawn()`** in third-party app sandboxes (preventing `ikernel`'s multi-process model for `launchd` + dozens of iOS/macOS daemons).
2. **No `seccomp` / `SIGSYS` syscall interception** on Darwin XNU (guest `svc #0x80` would directly invoke the host iPhone's own XNU kernel instead of `ikernel`, immediately crashing or violating host sandbox).
3. **Strict TXM/AMFI executable page signing** (forbidding mapping rewritten `dyld_shared_cache_arm64e` pages executable without JIT/unsigned-code privileges).

**Backend A (Native Darwin `ikernel` Port)** is **architecturally blocked on non-jailbroken stock iOS** without either a full userspace ARM64 CPU interpreter (re-implementing instruction-level `svc #0x80` trapping + single-process multi-tasking) or jailbreak/hypervisor entitlements unavailable to sideloaded IPAs.

**Backend B (Embedded Minimal Linux ARM64 via QEMU ARM64 TCI + Upstream `ikernel`)** is therefore selected as the **functional primary backend**, matching the architecture proven by UTM SE and Lomirium:
- Runs **without jailbreak** and **without mandatory JIT** (using QEMU TCG Interpreter / Threaded TCI, with optional JIT acceleration when legitimately attached via a debugger/JIT enabler).
- Provides a genuine Linux ARM64 kernel (`>= 6.1`) with full `SECCOMP`, `BPF`, `fork()`, `memfd_create`, `futex`, `epoll`, `VirtIO-Blk`, `VirtIO-Net`, and `VirtIO-Serial`.
- Runs the **unmodified upstream `ikernel` static ARM64 binary** cleanly inside an invisible, headless minimal Linux layer (zero Linux desktop, zero X11/Wayland overhead).
- Bridges `ikernel`'s native `HostLink` TCP (`27042` display/input, `27043` PCM audio) directly to Darwinarium's SwiftUI + Metal + `AVAudioEngine` frontend.
