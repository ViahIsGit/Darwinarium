// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Canonical product identity for Darwinarium (DKLabs).
/// Distinct from upstream iDroid in strict compliance with iDroid/TRADEMARKS.md.
public enum DarwinariumIdentity {
    public static let appName = "Darwinarium"
    public static let developer = "DKLabs"
    public static let version = "0.1.0-alpha"
    public static let codename = "Nebula"
    public static let bundleIdentifier = "space.dksocial.darwinarium"
    public static let upstreamRepository = "https://github.com/tiann/iDroid"
    public static let upstreamCommit = "0c6b13050abe5eb0cad2e418b95ab617aea28206"
    public static let defaultPanelPort: UInt16 = 27042
    public static let defaultAudioPort: UInt16 = 27043

    public static var fullDisplayVersion: String {
        "\(appName) \(version) (\(codename))"
    }
}
