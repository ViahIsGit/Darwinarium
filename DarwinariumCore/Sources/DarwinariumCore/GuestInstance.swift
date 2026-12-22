// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

public enum InstanceLifecycleState: String, Codable, Sendable {
    case firmwareRequired = "Firmware Required"
    case preparingFirmware = "Preparing Firmware"
    case stopped = "Stopped"
    case booting = "Booting"
    case running = "Running"
    case paused = "Paused"
    case suspended = "Suspended"
    case error = "Error"
}

public enum MacTouchInputMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case trackpad = "trackpad"
    case touchAsMouse = "touch_as_mouse"
    case directTouch = "direct_touch"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .trackpad: return "Trackpad (Recommended)"
        case .touchAsMouse: return "Touch as Mouse"
        case .directTouch: return "Direct Touchscreen"
        }
    }
}

/// Persistent configuration and metadata for a single isolated guest OS instance.
public struct GuestInstance: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let family: GuestOSFamily
    public let modelIdentifier: String
    public var osVersion: String
    public var buildNumber: String
    public var backend: ExecutionBackendKind
    public var executionMode: CPUExecutionMode
    public var memoryMiB: Int
    public var autoMemorySelection: Bool
    public var vcpuCount: Int
    public var resolution: ResolutionPreset
    public var dynamicResolutionEnabled: Bool
    public var targetFPS: Int
    public var enableNetwork: Bool
    public var enableAudio: Bool
    public var macInputMode: MacTouchInputMode
    public var state: InstanceLifecycleState
    public var createdAt: Date
    public var lastBootedAt: Date?
    public var occupiedBytes: Int64
    public var firmwareInstalled: Bool
    public var lastExitReason: String?
    public var lastScreenshotRelativePath: String?

    public init(
        id: UUID = UUID(),
        name: String,
        profile: GuestDeviceProfile,
        memoryMiB: Int? = nil,
        vcpuCount: Int = 2,
        resolution: ResolutionPreset? = nil,
        executionMode: CPUExecutionMode = .tcgOptionalJIT
    ) {
        self.id = id
        self.name = name
        self.family = profile.family
        self.modelIdentifier = profile.modelIdentifier
        self.osVersion = profile.osVersion
        self.buildNumber = profile.buildNumber
        self.backend = .embeddedLinuxQEMU
        self.executionMode = executionMode
        self.memoryMiB = memoryMiB ?? profile.recommendedRAMMiB
        self.autoMemorySelection = true
        self.vcpuCount = vcpuCount
        self.resolution = resolution ?? profile.defaultResolution
        self.dynamicResolutionEnabled = true
        self.targetFPS = 30
        self.enableNetwork = true
        self.enableAudio = true
        self.macInputMode = .trackpad
        self.state = .firmwareRequired
        self.createdAt = Date()
        self.lastBootedAt = nil
        self.occupiedBytes = 0
        self.firmwareInstalled = false
        self.lastExitReason = nil
        self.lastScreenshotRelativePath = nil
    }

    public var profile: GuestDeviceProfile {
        GuestDeviceProfile.catalog.first { $0.modelIdentifier == modelIdentifier }
            ?? GuestDeviceProfile.defaultProfile(for: family)
    }
}
