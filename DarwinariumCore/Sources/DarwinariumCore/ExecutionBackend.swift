// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge

/// Supported execution engines evaluated in Phase 2 of DarwinariumCore.
public enum ExecutionBackendKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case embeddedLinuxQEMU = "embedded_linux_qemu"
    case darwinNativeDiagnostic = "darwin_native_diagnostic"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .embeddedLinuxQEMU:
            return "Embedded Linux ARM64 (QEMU + ikernel)"
        case .darwinNativeDiagnostic:
            return "Darwin Native (Diagnostic Only)"
        }
    }

    public var isRunnableOnStockIOS: Bool {
        switch self {
        case .embeddedLinuxQEMU:
            return true
        case .darwinNativeDiagnostic:
            return false
        }
    }

    public var technicalSummary: String {
        switch self {
        case .embeddedLinuxQEMU:
            return "Boots an invisible headless Linux ARM64 kernel (seccomp/BPF, VirtIO-Blk/Net/Serial) inside QEMU ARM64 TCI (no-JIT default, optional JIT) to run upstream ikernel and genuine iOS/macOS/iPadOS guest userspaces."
        case .darwinNativeDiagnostic:
            return "Blocked on non-jailbroken iOS 27: XNU lacks seccomp syscall trapping, forbids fork()/posix_spawn() inside app sandboxes, and enforces AMFI/TXM executable signing on slide-0 rewritten dyld shared caches."
        }
    }
}

/// CPU execution strategy inside Backend B (QEMU ARM64).
public enum CPUExecutionMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case tciNoJIT = "tci_no_jit"
    case tcgOptionalJIT = "tcg_optional_jit"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .tciNoJIT:
            return "ARM64 Interpreter (No-JIT)"
        case .tcgOptionalJIT:
            return "TCG JIT (When Available)"
        }
    }

    public var bridgeMode: drw_exec_mode_t {
        switch self {
        case .tciNoJIT:
            return DRW_EXEC_TCI_INTERPRETER
        case .tcgOptionalJIT:
            return DRW_EXEC_TCG_JIT
        }
    }
}

/// Runtime JIT capability status detected legitimately from process flags (`CS_DEBUGGED`).
public enum JITRuntimeState: String, Codable, Sendable {
    case disabledNoJIT = "Disabled (No-JIT TCI)"
    case unavailableOnDevice = "Unavailable (Fallback to TCI)"
    case activeLegitimate = "Active (Debugger / Legitimate JIT)"

    public var isAccelerated: Bool {
        self == .activeLegitimate
    }
}

/// Evaluates Backend A blockers transparently so Diagnostics can report exact host constraints.
public struct DarwinNativeFeasibilityReport: Sendable, Equatable {
    public let sharedARM64Architecture: Bool
    public let hasSeccompEquivalent: Bool
    public let allowsForkInSandbox: Bool
    public let allowsUnsignedSlide0SharedCache: Bool
    public let allowsGuestPACKeyDisable: Bool
    public let recommendedBackend: ExecutionBackendKind

    public static let stockIOS27 = DarwinNativeFeasibilityReport(
        sharedARM64Architecture: true,
        hasSeccompEquivalent: false,
        allowsForkInSandbox: false,
        allowsUnsignedSlide0SharedCache: false,
        allowsGuestPACKeyDisable: false,
        recommendedBackend: .embeddedLinuxQEMU
    )
}
