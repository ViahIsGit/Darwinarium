// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge

/// Abstraction over the embedded QEMU ARM64 TCI / optional JIT engine.
public protocol VMRuntimeTransport: AnyObject, Sendable {
    func detectJITState(preferredMode: CPUExecutionMode) -> JITRuntimeState
    func startVM(
        spec: VMLaunchConfiguration,
        onSerialLine: @escaping @Sendable (String) -> Void,
        onExit: @escaping @Sendable (Int32, String) -> Void
    ) throws
    func pauseVM()
    func resumeVM()
    func sendSerialInput(_ text: String)
    func stopVM()
}

public struct VMLaunchConfiguration: Sendable {
    public let instance: GuestInstance
    public let approvedRAMMiB: Int
    public let approvedVCPUs: Int
    public let panelPort: UInt16
    public let audioPort: UInt16
    public let kernelPath: String
    public let initrdPath: String
    public let diskImagePath: String
    public let bootMode: String // "guest" or "probe"

    public init(
        instance: GuestInstance,
        approvedRAMMiB: Int,
        approvedVCPUs: Int,
        panelPort: UInt16,
        audioPort: UInt16,
        kernelPath: String,
        initrdPath: String,
        diskImagePath: String,
        bootMode: String = "guest"
    ) {
        self.instance = instance
        self.approvedRAMMiB = approvedRAMMiB
        self.approvedVCPUs = approvedVCPUs
        self.panelPort = panelPort
        self.audioPort = audioPort
        self.kernelPath = kernelPath
        self.initrdPath = initrdPath
        self.diskImagePath = diskImagePath
        self.bootMode = bootMode
    }

    public func formattedQEMUCmdline() -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return kernelPath.withCString { kPtr in
            initrdPath.withCString { iPtr in
                diskImagePath.withCString { dPtr in
                    instance.modelIdentifier.withCString { mPtr in
                        var spec = drw_vm_launch_spec_t(
                            guest_os: instance.family.bridgeOS,
                            exec_mode: instance.executionMode.bridgeMode,
                            ram_mib: UInt32(approvedRAMMiB),
                            vcpus: UInt32(approvedVCPUs),
                            panel_host_port: panelPort,
                            audio_host_port: audioPort,
                            ssh_or_diag_port: 0,
                            kernel_path: kPtr,
                            initrd_path: iPtr,
                            disk_image_path: dPtr,
                            guest_model: mPtr,
                            panel_width: UInt32(instance.resolution.width),
                            panel_height: UInt32(instance.resolution.height),
                            refresh_hz: UInt32(instance.targetFPS),
                            enable_network: instance.enableNetwork,
                            enable_pauth_impdef: false
                        )
                        let n = drw_format_qemu_cmdline(&spec, &buf, buf.count)
                        guard n > 0 else { return "" }
                        return String(cString: buf)
                    }
                }
            }
        }
    }
}

/// Orchestrates a live guest session: budget check -> Backend B QEMU launch ->
/// Linux serial parsing -> boot-stall watchdog -> HostLink panel & audio streaming.
public final class VirtualMachineSession: @unchecked Sendable {
    public let instance: GuestInstance
    public let diagnostics: DiagnosticsEngine
    public let telemetry: PerformanceTelemetryMonitor
    public let input: GuestInputController
    private let transport: VMRuntimeTransport
    private let store: InstanceStore
    private var watchdogTask: Task<Void, Never>?
    private let stallTimeoutSeconds: TimeInterval = 45.0

    #if canImport(Network)
    public let hostLink = HostLinkClient()
    #endif

    public var onFrameReceived: (@Sendable (FramebufferPacket) -> Void)?
    public var onCursorImage: (@Sendable (HardwareCursorImage) -> Void)?
    public var onCursorPosition: (@Sendable (HardwareCursorState) -> Void)?
    public var onColorMatrix: (@Sendable ([Float]) -> Void)?
    public var onAudioFormat: (@Sendable (AudioStreamFormat) -> Void)?
    public var onAudioPCM: (@Sendable (Data) -> Void)?
    public var onStateChanged: (@Sendable (InstanceLifecycleState) -> Void)?

    public init(
        instance: GuestInstance,
        store: InstanceStore,
        transport: VMRuntimeTransport,
        diagnostics: DiagnosticsEngine = DiagnosticsEngine(),
        telemetry: PerformanceTelemetryMonitor = PerformanceTelemetryMonitor()
    ) {
        self.instance = instance
        self.store = store
        self.transport = transport
        self.diagnostics = diagnostics
        self.telemetry = telemetry

        #if canImport(Network)
        let link = self.hostLink
        self.input = GuestInputController { data in
            link.send(data)
        }
        #else
        self.input = GuestInputController { _ in }
        #endif
        self.input.macInputMode = instance.macInputMode
    }

    public func start(kernelPath: String, initrdPath: String, bootMode: String = "guest") throws {
        let jitState = transport.detectJITState(preferredMode: instance.executionMode)
        diagnostics.resetForNewBoot(backend: instance.backend, jitState: jitState)
        telemetry.markBootStarted()

        guard instance.backend.isRunnableOnStockIOS else {
            let msg = "Backend A (Darwin Native) is blocked on non-jailbroken iOS 27: \(instance.backend.technicalSummary)"
            diagnostics.append(category: .error, message: msg)
            diagnostics.setBootStage(.failed)
            diagnostics.recordExitReason(msg)
            onStateChanged?(.error)
            throw NSError(domain: "DarwinariumSession", code: 2001, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        let requestedRAM: Int
        if bootMode == "probe" {
            requestedRAM = 1024
        } else {
            requestedRAM = instance.autoMemorySelection
                ? MemoryBudgetValidator.automaticRAMMiB(for: instance.family, executionMode: instance.executionMode)
                : instance.memoryMiB
        }

        let budget = MemoryBudgetValidator.evaluate(
            requestedRAMMiB: requestedRAM,
            requestedVCPUs: instance.vcpuCount,
            executionMode: instance.executionMode
        )
        diagnostics.append(category: .boot, message: "Memory validation: \(budget.reason)")
        guard budget.allowed else {
            diagnostics.setBootStage(.failed)
            diagnostics.recordExitReason(budget.reason)
            onStateChanged?(.error)
            throw NSError(domain: "DarwinariumSession", code: 2002, userInfo: [NSLocalizedDescriptionKey: budget.reason])
        }

        let diskPath = store.diskImageURL(for: instance.id).path
        let launchConfig = VMLaunchConfiguration(
            instance: instance,
            approvedRAMMiB: budget.approvedVMRAMMiB,
            approvedVCPUs: budget.approvedVCPUs,
            panelPort: DarwinariumIdentity.defaultPanelPort,
            audioPort: DarwinariumIdentity.defaultAudioPort,
            kernelPath: kernelPath,
            initrdPath: initrdPath,
            diskImagePath: diskPath,
            bootMode: bootMode
        )

        diagnostics.setBootStage(.startingVM)
        diagnostics.append(category: .boot, message: "QEMU ARM64 command: \(launchConfig.formattedQEMUCmdline())")
        onStateChanged?(.booting)

        #if canImport(Network)
        hostLink.onPacket = { [weak self] pkt in
            guard let self else { return }
            self.telemetry.markBootActivity()
            switch pkt {
            case .framebuffer(let fb):
                if self.diagnostics.currentBootStage != .ready {
                    self.diagnostics.setBootStage(.firstFrame)
                    self.diagnostics.append(category: .hostlink, message: "First real guest framebuffer: \(fb.width)x\(fb.height) seq=\(fb.sequence)")
                    self.diagnostics.setBootStage(.ready)
                    self.onStateChanged?(.running)
                }
                self.telemetry.recordPresentedFrame()
                self.onFrameReceived?(fb)
            case .cursorImage(let img):
                self.onCursorImage?(img)
            case .cursorPosition(let pos):
                self.onCursorPosition?(pos)
            case .colorMatrix(let mat):
                self.onColorMatrix?(mat)
            case .panelPower(let isOn, let hz, _):
                self.diagnostics.append(category: .hostlink, message: "Panel power=\(isOn) refresh=\(hz)Hz")
            }
        }
        hostLink.onAudioFormat = { [weak self] fmt in
            self?.diagnostics.append(category: .hostlink, message: "Audio stream: \(fmt.sampleRate)Hz \(fmt.channels)ch \(fmt.bitsPerSample)-bit")
            self?.onAudioFormat?(fmt)
        }
        hostLink.onAudioPCM = { [weak self] data in
            self?.onAudioPCM?(data)
        }
        hostLink.onStateChange = { [weak self] status in
            self?.diagnostics.append(category: .hostlink, message: status)
        }
        #endif

        startWatchdog()

        try transport.startVM(
            spec: launchConfig,
            onSerialLine: { [weak self] line in
                guard let self else { return }
                self.telemetry.markBootActivity()
                let cat: DiagnosticLogCategory = line.contains("ikernel") ? .ikernel : .linuxSerial
                self.diagnostics.append(category: cat, message: line)
                #if canImport(Network)
                if line.contains("[DARWINARIUM:STAGE=IKERNEL]") || line.contains("[DARWINARIUM:STAGE=GUEST_LAUNCHD]") {
                    self.hostLink.connect(
                        host: "127.0.0.1",
                        panelPort: launchConfig.panelPort,
                        audioPort: self.instance.enableAudio ? launchConfig.audioPort : nil
                    )
                }
                #endif
            },
            onExit: { [weak self] code, reason in
                guard let self else { return }
                self.watchdogTask?.cancel()
                #if canImport(Network)
                self.hostLink.disconnect()
                #endif
                self.diagnostics.recordExitReason("Exit code \(code): \(reason)")
                self.onStateChanged?(code == 0 ? .stopped : .error)
            }
        )
    }

    public func pause() {
        transport.pauseVM()
        diagnostics.append(category: .boot, message: "Guest paused by user or lifecycle suspension.")
        onStateChanged?(.paused)
    }

    public func resume() {
        transport.resumeVM()
        telemetry.markBootActivity()
        diagnostics.append(category: .boot, message: "Guest resumed.")
        onStateChanged?(.running)
    }

    public func stop(reason: String = "User requested shutdown") {
        watchdogTask?.cancel()
        watchdogTask = nil
        #if canImport(Network)
        hostLink.disconnect()
        #endif
        transport.stopVM()
        diagnostics.recordExitReason(reason)
        onStateChanged?(.stopped)
    }

    public func sendSerialCommand(_ cmd: String) {
        diagnostics.append(category: .linuxSerial, message: "> \(cmd)")
        transport.sendSerialInput(cmd + "\n")
    }

    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                let stage = self.diagnostics.currentBootStage
                if stage == .ready || stage == .idle || stage == .failed {
                    return
                }
                let silence = self.telemetry.secondsSinceLastBootActivity()
                if silence >= self.stallTimeoutSeconds && stage != .stalled {
                    self.diagnostics.setBootStage(.stalled)
                    self.diagnostics.append(
                        category: .error,
                        message: "Boot stall detected: no serial or framebuffer progress for \(Int(silence))s at stage '\(stage.rawValue)'. Inspect logs or abort session."
                    )
                }
            }
        }
    }
}
