// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge

/// Supported guest operating systems in Darwinarium.
public enum GuestOSFamily: String, Codable, CaseIterable, Sendable, Identifiable {
    case iOS = "ios"
    case macOS = "macos"
    case iPadOS = "ipados"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .iOS: return "iOS"
        case .macOS: return "macOS"
        case .iPadOS: return "iPadOS"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .iOS: return "iphone"
        case .macOS: return "laptopcomputer"
        case .iPadOS: return "ipad"
        }
    }

    public var bridgeOS: drw_guest_os_t {
        switch self {
        case .iOS: return DRW_GUEST_IOS
        case .macOS: return DRW_GUEST_MACOS
        case .iPadOS: return DRW_GUEST_IPADOS
        }
    }
}

/// Resolution preset selectable per instance (lower presets minimize memory & CPU usage).
public struct ResolutionPreset: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let width: Int
    public let height: Int
    public let ppi: Int

    public init(id: String, label: String, width: Int, height: Int, ppi: Int) {
        self.id = id
        self.label = label
        self.width = width
        self.height = height
        self.ppi = ppi
    }

    public var aspectRatio: Double {
        guard height > 0 else { return 1.0 }
        return Double(width) / Double(height)
    }

    public static let macOSPresets: [ResolutionPreset] = [
        ResolutionPreset(id: "mac-960x600", label: "960 × 600 (Low Memory)", width: 960, height: 600, ppi: 114),
        ResolutionPreset(id: "mac-1280x800", label: "1280 × 800 (Balanced 16:10)", width: 1280, height: 800, ppi: 144),
        ResolutionPreset(id: "mac-1440x900", label: "1440 × 900 (Standard)", width: 1440, height: 900, ppi: 160),
        ResolutionPreset(id: "mac-1920x1080", label: "1920 × 1080 (Full HD 16:9)", width: 1920, height: 1080, ppi: 160),
        ResolutionPreset(id: "mac-2560x1600", label: "2560 × 1600 (Native MBA M1)", width: 2560, height: 1600, ppi: 227)
    ]

    public static let iOSPresets: [ResolutionPreset] = [
        ResolutionPreset(id: "ios-585x1266", label: "585 × 1266 (Half-Res Fast)", width: 585, height: 1266, ppi: 230),
        ResolutionPreset(id: "ios-1170x2532", label: "1170 × 2532 (Native iPhone 14)", width: 1170, height: 2532, ppi: 460)
    ]

    public static let iPadOSPresets: [ResolutionPreset] = [
        ResolutionPreset(id: "ipad-744x1133", label: "744 × 1133 (Half-Res Fast)", width: 744, height: 1133, ppi: 163),
        ResolutionPreset(id: "ipad-1488x2266", label: "1488 × 2266 (Native iPad mini 6)", width: 1488, height: 2266, ppi: 326)
    ]

    public static func presets(for family: GuestOSFamily) -> [ResolutionPreset] {
        switch family {
        case .iOS: return iOSPresets
        case .macOS: return macOSPresets
        case .iPadOS: return iPadOSPresets
        }
    }

    public static func defaultPreset(for family: GuestOSFamily) -> ResolutionPreset {
        switch family {
        case .iOS: return iOSPresets[0]
        case .macOS: return macOSPresets[1]
        case .iPadOS: return iPadOSPresets[0]
        }
    }
}

/// Official Apple IPSW member descriptor used for resumable HTTP Range downloads.
public struct FirmwareMemberSpec: Codable, Hashable, Sendable {
    public let zipPath: String
    public let expectedCompressedSize: Int64
    public let expectedUncompressedSize: Int64

    public var filename: String {
        (zipPath as NSString).lastPathComponent
    }
}

/// Upstream-verified hardware & firmware target profile.
public struct GuestDeviceProfile: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let family: GuestOSFamily
    public let modelIdentifier: String
    public let marketingName: String
    public let osVersion: String
    public let buildNumber: String
    public let ipswURLString: String
    public let ipswTotalBytes: Int64
    public let requiredStorageBytes: Int64
    public let recommendedRAMMiB: Int
    public let minimumRAMMiB: Int
    public let defaultResolution: ResolutionPreset
    public let members: [FirmwareMemberSpec]

    /// Upstream-compatible iPhone 14 profile (iOS 27.2.1 / 24B156) from tiann/iDroid Device.java
    public static let iPhone14 = GuestDeviceProfile(
        id: "iPhone14,7",
        family: .iOS,
        modelIdentifier: "iPhone14,7",
        marketingName: "iPhone 14",
        osVersion: "27.2.1",
        buildNumber: "24B156",
        ipswURLString: "https://updates.cdn-apple.com/2026FallFCS/c88fcdd7-5c0b-4f57-81f3-42fc081327fc/iPhone14,7_27.2.1_24B156_Restore.ipsw",
        ipswTotalBytes: 11_435_790_353,
        requiredStorageBytes: 50_000_000_000,
        recommendedRAMMiB: 2048,
        minimumRAMMiB: 1536,
        defaultResolution: ResolutionPreset.iOSPresets[0],
        members: [
            FirmwareMemberSpec(zipPath: "Firmware/all_flash/DeviceTree.d27ap.im4p", expectedCompressedSize: 51_588, expectedUncompressedSize: 51_568),
            FirmwareMemberSpec(zipPath: "141-08824-252.dmg", expectedCompressedSize: 8_965_061, expectedUncompressedSize: 16_777_216),
            FirmwareMemberSpec(zipPath: "141-09773-235.dmg.aea", expectedCompressedSize: 2_415_919_104, expectedUncompressedSize: 2_415_919_104),
            FirmwareMemberSpec(zipPath: "141-10327-223.dmg.aea", expectedCompressedSize: 8_388_608_000, expectedUncompressedSize: 8_388_608_000)
        ]
    )

    /// Upstream-compatible MacBook Air M1 profile (macOS 27.2.1 / 26B131) from tiann/iDroid Device.java
    public static let macBookAirM1 = GuestDeviceProfile(
        id: "MacBookAir10,1",
        family: .macOS,
        modelIdentifier: "MacBookAir10,1",
        marketingName: "MacBook Air (M1)",
        osVersion: "27.2.1",
        buildNumber: "26B131",
        ipswURLString: "https://updates.cdn-apple.com/2026FallFCS/c202a724-db7e-4d56-917b-110aa0226507/UniversalMac_27.2.1_26B131_Restore.ipsw",
        ipswTotalBytes: 25_595_954_706,
        requiredStorageBytes: 65_000_000_000,
        recommendedRAMMiB: 2560,
        minimumRAMMiB: 2048,
        defaultResolution: ResolutionPreset.macOSPresets[1],
        members: [
            FirmwareMemberSpec(zipPath: "Firmware/all_flash/DeviceTree.j313ap.im4p", expectedCompressedSize: 43_125, expectedUncompressedSize: 43_208),
            FirmwareMemberSpec(zipPath: "141-12233-179.dmg", expectedCompressedSize: 32_865_328, expectedUncompressedSize: 54_525_952),
            FirmwareMemberSpec(zipPath: "141-12293-176.dmg.aea", expectedCompressedSize: 2_415_919_104, expectedUncompressedSize: 2_415_919_104),
            FirmwareMemberSpec(zipPath: "141-12228-174.dmg.aea", expectedCompressedSize: 11_274_289_152, expectedUncompressedSize: 11_274_289_152)
        ]
    )

    /// Upstream-compatible iPad mini 6 profile (iPadOS 27.2.1 / 24B156) from tiann/iDroid Device.java
    public static let iPadMini6 = GuestDeviceProfile(
        id: "iPad14,1",
        family: .iPadOS,
        modelIdentifier: "iPad14,1",
        marketingName: "iPad mini (6th generation)",
        osVersion: "27.2.1",
        buildNumber: "24B156",
        ipswURLString: "https://updates.cdn-apple.com/2026FallFCS/3817acb0-03ca-45b0-9e74-e37622c5d7a6/iPad_Fall_2021_27.2.1_24B156_Restore.ipsw",
        ipswTotalBytes: 11_076_975_641,
        requiredStorageBytes: 50_000_000_000,
        recommendedRAMMiB: 2048,
        minimumRAMMiB: 1536,
        defaultResolution: ResolutionPreset.iPadOSPresets[0],
        members: [
            FirmwareMemberSpec(zipPath: "Firmware/all_flash/DeviceTree.j310ap.im4p", expectedCompressedSize: 40_094, expectedUncompressedSize: 40_079),
            FirmwareMemberSpec(zipPath: "141-08824-252.dmg", expectedCompressedSize: 8_965_061, expectedUncompressedSize: 16_777_216),
            FirmwareMemberSpec(zipPath: "141-09336-234.dmg.aea", expectedCompressedSize: 2_415_919_104, expectedUncompressedSize: 2_415_919_104),
            FirmwareMemberSpec(zipPath: "141-10472-224.dmg.aea", expectedCompressedSize: 8_053_063_680, expectedUncompressedSize: 8_053_063_680)
        ]
    )

    public static let catalog: [GuestDeviceProfile] = [iPhone14, macBookAirM1, iPadMini6]

    public static func defaultProfile(for family: GuestOSFamily) -> GuestDeviceProfile {
        switch family {
        case .iOS: return iPhone14
        case .macOS: return macBookAirM1
        case .iPadOS: return iPadMini6
        }
    }

    public var totalDownloadBytes: Int64 {
        members.reduce(0) { $0 + $1.expectedCompressedSize }
    }
}
