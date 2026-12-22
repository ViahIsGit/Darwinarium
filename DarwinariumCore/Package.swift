// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-or-later

import PackageDescription

let package = Package(
    name: "DarwinariumCore",
    platforms: [
        .iOS(.v18),
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "DarwinariumCore",
            targets: ["DarwinariumCore"]
        ),
        .library(
            name: "CDarwinariumBridge",
            targets: ["CDarwinariumBridge"]
        )
    ],
    targets: [
        .target(
            name: "CDarwinariumBridge",
            path: "Sources/CDarwinariumBridge",
            publicHeadersPath: "include",
            cSettings: [
                .define("DARWINARIUM_VERSION", to: "\"0.1.0-alpha\""),
                .define("DARWINARIUM_CODENAME", to: "\"Nebula\"")
            ]
        ),
        .target(
            name: "DarwinariumCore",
            dependencies: ["CDarwinariumBridge"],
            path: "Sources/DarwinariumCore"
        ),
        .testTarget(
            name: "DarwinariumCoreTests",
            dependencies: ["DarwinariumCore", "CDarwinariumBridge"],
            path: "Tests/DarwinariumCoreTests"
        )
    ]
)
