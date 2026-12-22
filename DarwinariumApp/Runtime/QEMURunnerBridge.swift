// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import DarwinariumCore
import CDarwinariumBridge
#if canImport(Darwin)
import Darwin
#endif

/// Bridges DarwinariumCore's `VMRuntimeTransport` to the embedded QEMU ARM64 frameworks
/// packaged inside `Darwinarium.app/Frameworks/`:
///   - `qemu-aarch64-softmmu.framework`     (Threaded TCI — No-JIT default)
///   - `qemu-aarch64-softmmu-jit.framework` (TCG JIT — auto-selected when JIT is active)
public final class QEMURunnerBridge: VMRuntimeTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var isPaused = false
    private var activeTask: Task<Void, Never>?
    private var serialReaderTask: Task<Void, Never>?
    private var serialClientFD: Int32 = -1
    private var activeSerialSocketPath: String?

    public init() {}

    /// Always probes real OS JIT flags (`csops CS_DEBUGGED`, `P_TRACED`, `mmap MAP_JIT`)
    /// so UI and Diagnostics report accurate live status even when No-JIT fallback is selected.
    public func detectJITState(preferredMode: CPUExecutionMode) -> JITRuntimeState {
        let probe = JITProbeSnapshot.current()
        if probe.jitAvailable {
            return preferredMode == .tciNoJIT ? .disabledNoJIT : .activeLegitimate
        }
        return preferredMode == .tciNoJIT ? .disabledNoJIT : .unavailableOnDevice
    }

    private func resolveQEMUFrameworkPath(useJIT: Bool) -> (path: String, isJITBinary: Bool)? {
        guard let fwDir = Bundle.main.privateFrameworksPath else { return nil }
        let jitPath = (fwDir as NSString).appendingPathComponent("qemu-aarch64-softmmu-jit.framework/qemu-aarch64-softmmu-jit")
        let tciPath = (fwDir as NSString).appendingPathComponent("qemu-aarch64-softmmu.framework/qemu-aarch64-softmmu")
        let fm = FileManager.default
        if useJIT && fm.fileExists(atPath: jitPath) {
            return (jitPath, true)
        }
        if fm.fileExists(atPath: tciPath) {
            return (tciPath, false)
        }
        if fm.fileExists(atPath: jitPath) {
            return (jitPath, true)
        }
        return nil
    }

    public func startVM(
        spec: VMLaunchConfiguration,
        onSerialLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32, String) -> Void
    ) throws {
        let fm = FileManager.default
        let kernelExists = fm.fileExists(atPath: spec.kernelPath)
        let initrdExists = fm.fileExists(atPath: spec.initrdPath)

        guard kernelExists && initrdExists else {
            let missing = [
                kernelExists ? nil : "Linux ARM64 kernel (\(spec.kernelPath))",
                initrdExists ? nil : "Minimal initramfs (\(spec.initrdPath))"
            ].compactMap { $0 }.joined(separator: ", ")
            let msg = "Missing embedded LinuxGuest runtime assets: \(missing)."
            onSerialLine("[DARWINARIUM:STAGE=FAILED] \(msg)")
            onExit(2, msg)
            return
        }

        let probe = JITProbeSnapshot.current()
        onSerialLine("JIT Probe: \(probe.summary)")

        let wantJIT = probe.jitAvailable && (spec.instance.executionMode != .tciNoJIT)
        guard let resolved = resolveQEMUFrameworkPath(useJIT: wantJIT) else {
            let msg = "Embedded qemu-aarch64-softmmu.framework not found inside Darwinarium.app/Frameworks/."
            onSerialLine("[DARWINARIUM:STAGE=FAILED] \(msg)")
            onExit(78, msg)
            return
        }

        // Create a dedicated Unix socket for QEMU PL011 serial console I/O so we stream
        // every Linux kernel & ikernel line cleanly without hijacking host stdout.
        let tmpDir = FileManager.default.temporaryDirectory
        let serialSockPath = tmpDir.appendingPathComponent("drw-serial-\(UUID().uuidString.prefix(8)).sock").path
        unlink(serialSockPath)
        lock.lock()
        activeSerialSocketPath = serialSockPath
        lock.unlock()

        let osTag: String = {
            switch spec.instance.family {
            case .iOS: return "ios"
            case .macOS: return "macos"
            case .iPadOS: return "ipados"
            }
        }()

        let appendCmd = "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init darwinarium.mode=\(spec.bootMode) darwinarium.os=\(osTag) darwinarium.model=\(spec.instance.modelIdentifier) darwinarium.panel=\(spec.instance.resolution.width)x\(spec.instance.resolution.height)@\(spec.instance.targetFPS)"

        let accelArg = resolved.isJITBinary
            ? "tcg,thread=multi,tb-size=128"
            : "tcg,thread=multi,tb-size=64"

        var args: [String] = [
            "qemu-system-aarch64",
            "-L", Bundle.main.bundlePath,
            "-machine", "virt,gic-version=3",
            "-accel", accelArg,
            "-cpu", "max,pauth=off",
            "-smp", "\(spec.approvedVCPUs)",
            "-m", "\(spec.approvedRAMMiB)",
            "-nographic",
            "-monitor", "none",
            "-kernel", spec.kernelPath,
            "-initrd", spec.initrdPath,
            "-append", appendCmd,
            "-chardev", "socket,id=con0,path=\(serialSockPath),server=on,wait=off",
            "-serial", "chardev:con0"
        ]

        if fm.fileExists(atPath: spec.diskImagePath) {
            args.append(contentsOf: [
                "-drive", "if=none,file=\(spec.diskImagePath),format=raw,id=hd0,cache=writeback",
                "-device", "virtio-blk-device,drive=hd0"
            ])
        }

        if spec.instance.enableNetwork {
            args.append(contentsOf: [
                "-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:\(spec.panelPort)-:27042,hostfwd=tcp:127.0.0.1:\(spec.audioPort)-:27043",
                "-device", "virtio-net-device,netdev=net0"
            ])
        }

        onSerialLine("Engine: \(resolved.isJITBinary ? "QEMU ARM64 TCG JIT" : "QEMU ARM64 Threaded TCI (No-JIT)")")
        onSerialLine("Framework: \((resolved.path as NSString).lastPathComponent)")
        onSerialLine("Budget: \(spec.approvedRAMMiB) MiB RAM, \(spec.approvedVCPUs) vCPU(s), mode=\(spec.bootMode)")

        // Start serial socket reader loop in parallel so we catch earlycon output from byte 0
        startSerialSocketClient(socketPath: serialSockPath, onSerialLine: onSerialLine)

        activeTask?.cancel()
        activeTask = Task.detached(priority: .userInitiated) { [weak self] in
            var errBuf = [CChar](repeating: 0, count: 512)
            let cStrings = args.map { strdup($0) }
            defer {
                for p in cStrings { free(p) }
            }
            var cPtrs: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
            let rc: Int32 = resolved.path.withCString { dylibPtr in
                cPtrs.withUnsafeBufferPointer { buf in
                    drw_qemu_run_framework(dylibPtr, Int32(args.count), buf.baseAddress, &errBuf, errBuf.count)
                }
            }
            let errStr = String(cString: errBuf)
            self?.closeSerialSocket()
            if rc != 0 && !errStr.isEmpty {
                onSerialLine("[DARWINARIUM:STAGE=FAILED] \(errStr)")
                onExit(rc, errStr)
            } else {
                onExit(rc, rc == 0 ? "QEMU VM powered off cleanly" : "QEMU exited with code \(rc)")
            }
        }
    }

    private func startSerialSocketClient(socketPath: String, onSerialLine: @escaping @Sendable (String) -> Void) {
        serialReaderTask?.cancel()
        serialReaderTask = Task.detached(priority: .utility) { [weak self] in
            var fd: Int32 = -1
            for _ in 0..<80 {
                if Task.isCancelled { return }
                let s = socket(AF_UNIX, SOCK_STREAM, 0)
                if s < 0 { break }
                var addr = sockaddr_un()
                addr.sun_family = sa_family_t(AF_UNIX)
                let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
                _ = socketPath.withCString { cstr in
                    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                            strncpy(dst, cstr, maxLen - 1)
                        }
                    }
                }
                let res = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                        connect(s, sptr, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                if res == 0 {
                    fd = s
                    break
                }
                close(s)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }

            guard fd >= 0 else { return }
            self?.lock.lock()
            self?.serialClientFD = fd
            self?.lock.unlock()

            var lineBuf = Data()
            var readBuf = [UInt8](repeating: 0, count: 4096)
            while !Task.isCancelled {
                let n = read(fd, &readBuf, readBuf.count)
                if n <= 0 { break }
                for i in 0..<n {
                    let b = readBuf[i]
                    if b == 0x0A { // '\n'
                        if let str = String(data: lineBuf, encoding: .utf8) {
                            let clean = str.replacingOccurrences(of: "\r", with: "")
                            if !clean.isEmpty {
                                onSerialLine(clean)
                            }
                        }
                        lineBuf.removeAll(keepingCapacity: true)
                    } else {
                        lineBuf.append(b)
                        if lineBuf.count > 2048 {
                            if let str = String(data: lineBuf, encoding: .utf8) {
                                onSerialLine(str)
                            }
                            lineBuf.removeAll(keepingCapacity: true)
                        }
                    }
                }
            }
            self?.closeSerialSocket()
        }
    }

    private func closeSerialSocket() {
        lock.lock()
        if serialClientFD >= 0 {
            close(serialClientFD)
            serialClientFD = -1
        }
        if let p = activeSerialSocketPath {
            unlink(p)
            activeSerialSocketPath = nil
        }
        lock.unlock()
    }

    public func pauseVM() {
        lock.lock()
        isPaused = true
        lock.unlock()
    }

    public func resumeVM() {
        lock.lock()
        isPaused = false
        lock.unlock()
    }

    public func sendSerialInput(_ text: String) {
        lock.lock()
        let fd = serialClientFD
        lock.unlock()
        guard fd >= 0 else { return }
        let bytes = Array(text.utf8)
        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                _ = write(fd, base, bytes.count)
            }
        }
    }

    public func stopVM() {
        sendSerialInput("poweroff -f\n")
        serialReaderTask?.cancel()
        serialReaderTask = nil
        activeTask?.cancel()
        activeTask = nil
        closeSerialSocket()
    }
}
