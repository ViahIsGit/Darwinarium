// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge

public enum BootStage: String, Codable, Sendable {
    case idle = "Idle"
    case validatingBudget = "Validating Memory Budget"
    case startingVM = "Starting QEMU ARM64 VM"
    case linuxKernel = "Linux ARM64 Kernel Booting"
    case linuxInit = "Minimal Linux Init & Seccomp Check"
    case ikernelStart = "Launching Upstream ikernel"
    case guestLaunchd = "Booting Guest /sbin/launchd"
    case firstFrame = "First Real Framebuffer Received"
    case ready = "Guest OS Running"
    case stalled = "Boot Stall Detected"
    case failed = "Boot Failed"

    public init(bridgeStage: drw_boot_stage_t) {
        switch bridgeStage {
        case DRW_BOOT_VALIDATING_BUDGET: self = .validatingBudget
        case DRW_BOOT_STARTING_VM:       self = .startingVM
        case DRW_BOOT_LINUX_KERNEL:      self = .linuxKernel
        case DRW_BOOT_LINUX_INIT:        self = .linuxInit
        case DRW_BOOT_IKERNEL_START:     self = .ikernelStart
        case DRW_BOOT_GUEST_LAUNCHD:     self = .guestLaunchd
        case DRW_BOOT_FIRST_FRAME:       self = .firstFrame
        case DRW_BOOT_READY:             self = .ready
        case DRW_BOOT_STALLED:           self = .stalled
        case DRW_BOOT_FAILED:            self = .failed
        default:                         self = .idle
        }
    }

    public var bridgeStage: drw_boot_stage_t {
        switch self {
        case .idle:             return DRW_BOOT_IDLE
        case .validatingBudget: return DRW_BOOT_VALIDATING_BUDGET
        case .startingVM:       return DRW_BOOT_STARTING_VM
        case .linuxKernel:      return DRW_BOOT_LINUX_KERNEL
        case .linuxInit:        return DRW_BOOT_LINUX_INIT
        case .ikernelStart:     return DRW_BOOT_IKERNEL_START
        case .guestLaunchd:     return DRW_BOOT_GUEST_LAUNCHD
        case .firstFrame:       return DRW_BOOT_FIRST_FRAME
        case .ready:            return DRW_BOOT_READY
        case .stalled:          return DRW_BOOT_STALLED
        case .failed:           return DRW_BOOT_FAILED
        }
    }
}

public enum DiagnosticLogCategory: String, Codable, Sendable, CaseIterable {
    case boot = "BOOT"
    case linuxSerial = "LINUX"
    case ikernel = "IKERNEL"
    case firmware = "FIRMWARE"
    case hostlink = "HOSTLINK"
    case error = "ERROR"
}

public struct DiagnosticLogEntry: Identifiable, Codable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let category: DiagnosticLogCategory
    public let message: String

    public init(category: DiagnosticLogCategory, message: String, timestamp: Date = Date()) {
        self.id = UUID()
        self.timestamp = timestamp
        self.category = category
        self.message = message
    }
}

/// Central diagnostic recorder: boot logs, Linux serial console, ikernel logs,
/// firmware errors, boot stage progression, stall watchdog, and TXT/ZIP export.
public final class DiagnosticsEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let maxEntries = 4_000
    private var entries: [DiagnosticLogEntry] = []
    public private(set) var currentBootStage: BootStage = .idle
    public private(set) var lastExitReason: String = "None"
    public private(set) var firmwareErrors: [String] = []
    public private(set) var activeBackend: ExecutionBackendKind = .embeddedLinuxQEMU
    public private(set) var jitState: JITRuntimeState = .disabledNoJIT

    public var onLogAdded: (@Sendable (DiagnosticLogEntry) -> Void)?
    public var onStageChanged: (@Sendable (BootStage) -> Void)?

    public init() {}

    public func resetForNewBoot(backend: ExecutionBackendKind, jitState: JITRuntimeState) {
        lock.lock()
        entries.removeAll(keepingCapacity: true)
        currentBootStage = .validatingBudget
        activeBackend = backend
        self.jitState = jitState
        lock.unlock()
        append(category: .boot, message: "=== \(DarwinariumIdentity.fullDisplayVersion) Boot Session ===")
        append(category: .boot, message: "Backend: \(backend.displayName) | JIT: \(jitState.rawValue)")
    }

    public func append(category: DiagnosticLogCategory, message: String) {
        let entry = DiagnosticLogEntry(category: category, message: message)
        var stageUpdated: BootStage? = nil

        lock.lock()
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        if category == .firmware && (message.localizedCaseInsensitiveContains("error") || message.localizedCaseInsensitiveContains("fail")) {
            firmwareErrors.append(message)
        }
        if category == .linuxSerial || category == .ikernel || category == .boot {
            let nextBridge = message.withCString { cstr in
                drw_parse_boot_stage_line(cstr, currentBootStage.bridgeStage)
            }
            let nextStage = BootStage(bridgeStage: nextBridge)
            if nextStage != currentBootStage {
                currentBootStage = nextStage
                stageUpdated = nextStage
            }
        }
        lock.unlock()

        onLogAdded?(entry)
        if let stageUpdated {
            onStageChanged?(stageUpdated)
        }
    }

    public func setBootStage(_ stage: BootStage) {
        lock.lock()
        currentBootStage = stage
        lock.unlock()
        onStageChanged?(stage)
    }

    public func recordExitReason(_ reason: String) {
        lock.lock()
        lastExitReason = reason
        lock.unlock()
        append(category: .boot, message: "Session terminated: \(reason)")
    }

    public func recordFirmwareError(_ error: String) {
        lock.lock()
        firmwareErrors.append(error)
        lock.unlock()
        append(category: .firmware, message: "ERROR: \(error)")
    }

    public func snapshotEntries(category: DiagnosticLogCategory? = nil) -> [DiagnosticLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        if let category {
            return entries.filter { $0.category == category }
        }
        return entries
    }

    public func renderTextReport(instance: GuestInstance?, telemetry: PerformanceSnapshot) -> String {
        lock.lock()
        let all = entries
        let stage = currentBootStage
        let exitReason = lastExitReason
        let fwErrs = firmwareErrors
        let backend = activeBackend
        let jit = jitState
        lock.unlock()

        let iso = ISO8601DateFormatter()
        var lines: [String] = []
        lines.append("============================================================")
        lines.append("\(DarwinariumIdentity.fullDisplayVersion) — Diagnostics Report")
        lines.append("Developer: \(DarwinariumIdentity.developer) | Bundle ID: \(DarwinariumIdentity.bundleIdentifier)")
        lines.append("Generated: \(iso.string(from: Date()))")
        lines.append("Upstream iDroid Commit: \(DarwinariumIdentity.upstreamCommit)")
        lines.append("============================================================")
        if let instance {
            lines.append("Instance: \(instance.name) (\(instance.family.displayName) \(instance.osVersion) / \(instance.modelIdentifier))")
            lines.append("Configured RAM: \(instance.memoryMiB) MiB | vCPUs: \(instance.vcpuCount) | Resolution: \(instance.resolution.width)x\(instance.resolution.height)")
        }
        lines.append("Backend: \(backend.displayName)")
        lines.append("JIT State: \(jit.rawValue)")
        lines.append("Last Boot Stage Reached: \(stage.rawValue)")
        lines.append("Last Exit Reason: \(exitReason)")
        lines.append(String(format: "Host Physical RAM: %.2f GiB", Double(telemetry.physicalRAMBytes) / 1_073_741_824.0))
        lines.append(String(format: "Process Resident RAM: %.1f MiB", Double(telemetry.residentRAMBytes) / 1_048_576.0))
        lines.append(String(format: "Process Available RAM: %.1f MiB", Double(telemetry.processAvailableRAMBytes) / 1_048_576.0))
        lines.append("Thermal State: \(telemetry.thermalLevel.rawValue) | Memory Pressure: \(telemetry.memoryPressure.rawValue)")
        lines.append(String(format: "Real FPS: %.1f (Frames Presented: %llu)", telemetry.measuredFPS, telemetry.framesPresented))
        if !fwErrs.isEmpty {
            lines.append("")
            lines.append("--- Firmware Errors ---")
            lines.append(contentsOf: fwErrs)
        }
        lines.append("")
        lines.append("--- Event & Console Logs (\(all.count) entries) ---")
        for e in all {
            lines.append("[\(iso.string(from: e.timestamp))] [\(e.category.rawValue)] \(e.message)")
        }
        return lines.joined(separator: "\n")
    }

    /// Exports diagnostics report to a `.txt` file on disk.
    public func exportTextReport(to directory: URL, instance: GuestInstance?, telemetry: PerformanceSnapshot) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let url = directory.appendingPathComponent("Darwinarium-Diagnostics-\(stamp).txt")
        let report = renderTextReport(instance: instance, telemetry: telemetry)
        try report.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Exports diagnostics bundle as a standards-compliant uncompressed ZIP archive containing
    /// `report.txt`, `linux-serial.log`, and `ikernel.log` (pure Swift, zero external dependencies).
    public func exportZipArchive(to directory: URL, instance: GuestInstance?, telemetry: PerformanceSnapshot) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let url = directory.appendingPathComponent("Darwinarium-Diagnostics-\(stamp).zip")

        let reportData = Data(renderTextReport(instance: instance, telemetry: telemetry).utf8)
        let serialData = Data(snapshotEntries(category: .linuxSerial).map(\.message).joined(separator: "\n").utf8)
        let ikernelData = Data(snapshotEntries(category: .ikernel).map(\.message).joined(separator: "\n").utf8)

        let files: [(String, Data)] = [
            ("report.txt", reportData),
            ("linux-serial.log", serialData),
            ("ikernel.log", ikernelData)
        ]

        let archive = Self.buildStoreZip(entries: files)
        try archive.write(to: url, options: .atomic)
        return url
    }

    /// Minimal RFC-compatible Store (method 0) ZIP archive writer for diagnostics export.
    public static func buildStoreZip(entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var centralDir = Data()

        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let crc = FirmwareManager.crc32Update(crc: 0, data: entry.data)
            let offset = UInt32(out.count)
            let size = UInt32(entry.data.count)

            // Local file header
            appendU32(&out, 0x04034B50)
            appendU16(&out, 20)
            appendU16(&out, 0)
            appendU16(&out, 0) // store
            appendU16(&out, 0)
            appendU16(&out, 0)
            appendU32(&out, crc)
            appendU32(&out, size)
            appendU32(&out, size)
            appendU16(&out, UInt16(nameBytes.count))
            appendU16(&out, 0)
            out.append(nameBytes)
            out.append(entry.data)

            // Central directory header
            appendU32(&centralDir, 0x02014B50)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 20)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, crc)
            appendU32(&centralDir, size)
            appendU32(&centralDir, size)
            appendU16(&centralDir, UInt16(nameBytes.count))
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU16(&centralDir, 0)
            appendU32(&centralDir, 0)
            appendU32(&centralDir, offset)
            centralDir.append(nameBytes)
        }

        let cdOffset = UInt32(out.count)
        let cdSize = UInt32(centralDir.count)
        out.append(centralDir)

        // End of central directory
        appendU32(&out, 0x06054B50)
        appendU16(&out, 0)
        appendU16(&out, 0)
        appendU16(&out, UInt16(entries.count))
        appendU16(&out, UInt16(entries.count))
        appendU32(&out, cdSize)
        appendU32(&out, cdOffset)
        appendU16(&out, 0)
        return out
    }
}
