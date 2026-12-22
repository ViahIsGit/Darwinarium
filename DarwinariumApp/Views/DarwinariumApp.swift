// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import DarwinariumCore

/// Observable application coordinator managing persisted guest instances, active VM session,
/// Metal presenter, AVAudioEngine sink, firmware jobs, and safe background suspension.
@MainActor
final class DarwinariumAppState: ObservableObject {
    @Published var instances: [GuestInstance] = []
    @Published var activeInstance: GuestInstance?
    @Published var activeSession: VirtualMachineSession?
    @Published var activeLifecycleState: InstanceLifecycleState = .stopped
    @Published var activeBootStage: BootStage = .idle
    @Published var liveLogs: [DiagnosticLogEntry] = []
    @Published var telemetry: PerformanceSnapshot = .idle
    @Published var firmwareProgress: FirmwareProgress = .idle
    @Published var isSessionPresented: Bool = false
    @Published var lastErrorBanner: String?
    @Published var jitProbe: JITProbeSnapshot = .current()

    let store = InstanceStore()
    let firmwareManager = FirmwareManager()
    let renderer = MetalFramebufferRenderer()
    let audioOutput = AudioEngineOutput()
    let transport = QEMURunnerBridge()
    #if canImport(UIKit)
    let externalDisplay = ExternalDisplayController()
    #endif

    private var telemetryTimer: Task<Void, Never>?

    init() {
        refreshJITStatus()
        reloadInstances()
        if instances.isEmpty {
            seedInitialCatalog()
        }
    }

    func refreshJITStatus() {
        jitProbe = JITProbeSnapshot.current()
    }

    func requestStikDebugJIT() {
        refreshJITStatus()
        #if canImport(UIKit)
        guard let url = StikDebugURLBuilder.enableJITURL(pid: jitProbe.pid) else { return }
        UIApplication.shared.open(url)
        #endif
    }

    func reloadInstances() {
        instances = store.loadAll()
    }

    private func seedInitialCatalog() {
        let ios = GuestInstance(name: "iPhone 14 — iOS 27.2.1", profile: .iPhone14)
        let mac = GuestInstance(name: "MacBook Air M1 — macOS 27.2.1", profile: .macBookAirM1)
        let ipad = GuestInstance(name: "iPad mini 6 — iPadOS 27.2.1", profile: .iPadMini6)
        _ = try? store.save(ios)
        _ = try? store.save(mac)
        _ = try? store.save(ipad)
        reloadInstances()
    }

    func createInstance(_ instance: GuestInstance) {
        do {
            _ = try store.save(instance)
            reloadInstances()
        } catch {
            lastErrorBanner = "Failed to save instance: \(error.localizedDescription)"
        }
    }

    func updateInstance(_ instance: GuestInstance) {
        do {
            _ = try store.save(instance)
            reloadInstances()
        } catch {
            lastErrorBanner = "Failed to update instance: \(error.localizedDescription)"
        }
    }

    func deleteInstance(_ instance: GuestInstance) {
        do {
            try store.delete(id: instance.id)
            reloadInstances()
        } catch {
            lastErrorBanner = "Failed to delete instance: \(error.localizedDescription)"
        }
    }

    func launchProbeSelfTest() {
        let probeInstance = instances.first ?? GuestInstance(name: "Linux ARM64 + ikernel Probe (P3)", profile: .iPhone14)
        launch(instance: probeInstance, bootMode: "probe")
    }

    func launch(instance: GuestInstance, bootMode: String = "guest") {
        DarwinariumTheme.triggerHaptic(.medium)
        refreshJITStatus()
        lastErrorBanner = nil
        liveLogs = []
        activeBootStage = .validatingBudget
        activeLifecycleState = .booting

        var mutable = instance
        mutable.lastBootedAt = Date()
        mutable.state = .booting
        if bootMode == "guest" {
            _ = try? store.save(mutable)
            reloadInstances()
        }

        let diag = DiagnosticsEngine()
        let perf = PerformanceTelemetryMonitor()
        let session = VirtualMachineSession(
            instance: mutable,
            store: store,
            transport: transport,
            diagnostics: diag,
            telemetry: perf
        )

        diag.onLogAdded = { [weak self] entry in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.liveLogs.append(entry)
                if self.liveLogs.count > 1500 {
                    self.liveLogs.removeFirst(self.liveLogs.count - 1500)
                }
            }
        }
        diag.onStageChanged = { [weak self] stage in
            Task { @MainActor [weak self] in
                self?.activeBootStage = stage
            }
        }

        session.onFrameReceived = { [weak self] fb in
            self?.renderer.uploadFramebuffer(fb)
        }
        session.onCursorImage = { [weak self] cur in
            self?.renderer.uploadCursorImage(cur)
        }
        session.onCursorPosition = { [weak self] pos in
            self?.renderer.updateCursorPosition(pos)
        }
        session.onColorMatrix = { [weak self] mat in
            self?.renderer.updateColorMatrix(mat)
        }
        session.onAudioFormat = { [weak self] fmt in
            self?.audioOutput.configure(format: fmt)
            self?.audioOutput.start()
        }
        session.onAudioPCM = { [weak self] pcm in
            self?.audioOutput.enqueuePCM(pcm)
        }
        session.onStateChanged = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeLifecycleState = state
                if bootMode == "guest", var cur = self.activeInstance {
                    cur.state = state
                    cur.lastExitReason = session.diagnostics.lastExitReason
                    _ = try? self.store.save(cur)
                    self.activeInstance = cur
                    self.reloadInstances()
                }
            }
        }

        self.activeInstance = mutable
        self.activeSession = session
        self.isSessionPresented = true
        startTelemetryPolling(for: mutable, perf: perf)

        let kernelPath = Bundle.main.path(forResource: "Image", ofType: nil, inDirectory: "LinuxGuest")
            ?? store.baseDirectory.appendingPathComponent("LinuxGuest/Image").path
        let initrdPath = Bundle.main.path(forResource: "initramfs.cpio", ofType: "gz", inDirectory: "LinuxGuest")
            ?? store.baseDirectory.appendingPathComponent("LinuxGuest/initramfs.cpio.gz").path

        do {
            try session.start(kernelPath: kernelPath, initrdPath: initrdPath, bootMode: bootMode)
        } catch {
            lastErrorBanner = error.localizedDescription
            activeBootStage = .failed
            activeLifecycleState = .error
        }
    }

    func captureCurrentScreenshot() -> Bool {
        guard let inst = activeInstance,
              let png = renderer.capturePNGScreenshot() else { return false }
        let url = store.screenshotURL(for: inst.id)
        do {
            try png.write(to: url, options: .atomic)
            var updated = inst
            updated.lastScreenshotRelativePath = "last_session.png"
            _ = try? store.save(updated)
            reloadInstances()
            DarwinariumTheme.triggerHaptic(.light)
            return true
        } catch {
            return false
        }
    }

    func suspendForBackground() {
        guard activeLifecycleState == .running || activeLifecycleState == .booting else { return }
        _ = captureCurrentScreenshot()
        activeSession?.pause()
        audioOutput.stop()
        activeLifecycleState = .suspended
    }

    func shutdownActiveSession(reason: String = "User shut down session") {
        _ = captureCurrentScreenshot()
        telemetryTimer?.cancel()
        telemetryTimer = nil
        audioOutput.stop()
        activeSession?.stop(reason: reason)
        activeSession = nil
        isSessionPresented = false
        reloadInstances()
    }

    private func startTelemetryPolling(for instance: GuestInstance, perf: PerformanceTelemetryMonitor) {
        telemetryTimer?.cancel()
        telemetryTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.telemetry = perf.captureSnapshot(
                    targetFPS: instance.targetFPS,
                    dynamicScalingEnabled: instance.dynamicResolutionEnabled
                )
            }
        }
    }
}

@main
struct DarwinariumApp: App {
    @StateObject private var appState = DarwinariumAppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(appState)
                .tint(DarwinariumTheme.accentPurple)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        appState.suspendForBackground()
                    } else if phase == .active {
                        appState.refreshJITStatus()
                    }
                }
        }
    }
}
