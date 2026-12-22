// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge
#if canImport(Darwin)
import Darwin
#endif

public struct MemoryBudgetEvaluation: Sendable, Equatable {
    public let allowed: Bool
    public let approvedVMRAMMiB: Int
    public let approvedVCPUs: Int
    public let hostReserveMiB: Int
    public let physicalRAMBytes: UInt64
    public let processAvailableBytes: UInt64
    public let reason: String
}

/// Validates memory & CPU budgets before VM start.
/// Never assumes full 8 GB physical RAM on iPhone 16 is available to an app process.
public enum MemoryBudgetValidator {
    public static func currentPhysicalRAMBytes() -> UInt64 {
        ProcessInfo.processInfo.physicalMemory
    }

    public static func currentProcessAvailableBytes() -> UInt64 {
        #if os(iOS) || os(tvOS) || os(visionOS)
        return UInt64(os_proc_available_memory())
        #else
        // Conservative estimate on non-iOS test hosts (50% of physical RAM)
        return ProcessInfo.processInfo.physicalMemory / 2
        #endif
    }

    public static func evaluate(
        requestedRAMMiB: Int,
        requestedVCPUs: Int,
        executionMode: CPUExecutionMode,
        physicalRAMBytes: UInt64 = currentPhysicalRAMBytes(),
        processAvailableBytes: UInt64 = currentProcessAvailableBytes()
    ) -> MemoryBudgetEvaluation {
        var req = drw_budget_request_t(
            physical_ram_bytes: physicalRAMBytes,
            process_available_bytes: processAvailableBytes,
            requested_vm_ram_mib: UInt32(max(0, requestedRAMMiB)),
            requested_vcpus: UInt32(max(1, requestedVCPUs)),
            exec_mode: executionMode.bridgeMode
        )
        var res = drw_budget_result_t()
        drw_validate_memory_budget(&req, &res)

        let reasonStr = withUnsafePointer(to: res.reason) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 256) { cstr in
                String(cString: cstr)
            }
        }

        return MemoryBudgetEvaluation(
            allowed: res.allowed,
            approvedVMRAMMiB: Int(res.approved_vm_ram_mib),
            approvedVCPUs: Int(res.approved_vcpus),
            hostReserveMiB: Int(res.host_reserve_mib),
            physicalRAMBytes: physicalRAMBytes,
            processAvailableBytes: processAvailableBytes,
            reason: reasonStr
        )
    }

    /// Selects an automatic RAM budget tuned for the current device's live Jetsam headroom.
    public static func automaticRAMMiB(for family: GuestOSFamily, executionMode: CPUExecutionMode) -> Int {
        let profile = GuestDeviceProfile.defaultProfile(for: family)
        let eval = evaluate(
            requestedRAMMiB: profile.recommendedRAMMiB,
            requestedVCPUs: 2,
            executionMode: executionMode
        )
        return eval.allowed ? eval.approvedVMRAMMiB : profile.minimumRAMMiB
    }
}
