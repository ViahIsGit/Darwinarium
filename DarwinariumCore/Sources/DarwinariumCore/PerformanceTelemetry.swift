// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum HostThermalLevel: String, Codable, Sendable {
    case nominal = "Nominal"
    case fair = "Fair"
    case serious = "Serious"
    case critical = "Critical"

    public var dynamicScaleMultiplier: Double {
        switch self {
        case .nominal:  return 1.0
        case .fair:     return 0.90
        case .serious:  return 0.75
        case .critical: return 0.60
        }
    }

    public var recommendedFPSCap: Int {
        switch self {
        case .nominal:  return 60
        case .fair:     return 45
        case .serious:  return 30
        case .critical: return 20
        }
    }
}

public enum MemoryPressureLevel: String, Codable, Sendable {
    case normal = "Normal"
    case warning = "Elevated"
    case critical = "Critical"
}

public struct PerformanceSnapshot: Sendable, Equatable {
    public let measuredFPS: Double
    public let residentRAMBytes: UInt64
    public let processAvailableRAMBytes: UInt64
    public let physicalRAMBytes: UInt64
    public let thermalLevel: HostThermalLevel
    public let memoryPressure: MemoryPressureLevel
    public let dynamicScaleFactor: Double
    public let effectiveFPSCap: Int
    public let framesPresented: UInt64
    public let bootElapsedSeconds: TimeInterval

    public static let idle = PerformanceSnapshot(
        measuredFPS: 0,
        residentRAMBytes: 0,
        processAvailableRAMBytes: 0,
        physicalRAMBytes: ProcessInfo.processInfo.physicalMemory,
        thermalLevel: .nominal,
        memoryPressure: .normal,
        dynamicScaleFactor: 1.0,
        effectiveFPSCap: 30,
        framesPresented: 0,
        bootElapsedSeconds: 0
    )
}

/// Tracks real runtime FPS, resident memory footprint, live Jetsam headroom,
/// thermal state, dynamic resolution scale, and boot stall watchdogs.
public final class PerformanceTelemetryMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var frameTimestamps: [TimeInterval] = []
    private var totalFrames: UInt64 = 0
    private var bootStartTime: TimeInterval?
    private var lastProgressTime: TimeInterval = Date().timeIntervalSinceReferenceDate

    public init() {}

    public func markBootStarted() {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSinceReferenceDate
        bootStartTime = now
        lastProgressTime = now
        frameTimestamps.removeAll()
        totalFrames = 0
    }

    public func markBootActivity() {
        lock.lock()
        defer { lock.unlock() }
        lastProgressTime = Date().timeIntervalSinceReferenceDate
    }

    public func recordPresentedFrame() {
        lock.lock()
        defer { lock.unlock() }
        let now = Date().timeIntervalSinceReferenceDate
        totalFrames += 1
        lastProgressTime = now
        frameTimestamps.append(now)
        let cutoff = now - 1.5
        if let firstValid = frameTimestamps.firstIndex(where: { $0 >= cutoff }), firstValid > 0 {
            frameTimestamps.removeFirst(firstValid)
        }
    }

    public func secondsSinceLastBootActivity() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return max(0, Date().timeIntervalSinceReferenceDate - lastProgressTime)
    }

    public func captureSnapshot(targetFPS: Int, dynamicScalingEnabled: Bool) -> PerformanceSnapshot {
        lock.lock()
        let now = Date().timeIntervalSinceReferenceDate
        let cutoff = now - 1.0
        let recent = frameTimestamps.filter { $0 >= cutoff }
        let fps = Double(recent.count)
        let presented = totalFrames
        let elapsed = bootStartTime.map { max(0, now - $0) } ?? 0
        lock.unlock()

        let thermal = Self.currentThermalLevel()
        let resident = Self.currentResidentMemoryBytes()
        let available = MemoryBudgetValidator.currentProcessAvailableBytes()
        let physical = MemoryBudgetValidator.currentPhysicalRAMBytes()

        let pressure: MemoryPressureLevel
        if available < (384 * 1024 * 1024) {
            pressure = .critical
        } else if available < (768 * 1024 * 1024) {
            pressure = .warning
        } else {
            pressure = .normal
        }

        let scale = dynamicScalingEnabled ? thermal.dynamicScaleMultiplier : 1.0
        let cap = min(targetFPS, thermal.recommendedFPSCap)

        return PerformanceSnapshot(
            measuredFPS: fps,
            residentRAMBytes: resident,
            processAvailableRAMBytes: available,
            physicalRAMBytes: physical,
            thermalLevel: thermal,
            memoryPressure: pressure,
            dynamicScaleFactor: scale,
            effectiveFPSCap: cap,
            framesPresented: presented,
            bootElapsedSeconds: elapsed
        )
    }

    public static func currentThermalLevel() -> HostThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:  return .nominal
        case .fair:     return .fair
        case .serious:  return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    public static func currentResidentMemoryBytes() -> UInt64 {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kerr == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
        #else
        return 0
        #endif
    }
}
