// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
#if canImport(UIKit)
import UIKit

/// Detects external displays (AirPlay / USB-C HDMI / DisplayPort) and mirrors or extends
/// the Metal guest framebuffer so the iPhone screen can act exclusively as a macOS trackpad.
@MainActor
final class ExternalDisplayController: ObservableObject {
    @Published private(set) var isExternalDisplayConnected: Bool = false
    @Published private(set) var externalResolutionText: String = "None"
    private var externalWindow: UIWindow?

    init() {
        refreshExternalScreens()
        NotificationCenter.default.addObserver(
            forName: UIScreen.didConnectNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshExternalScreens() }
        }
        NotificationCenter.default.addObserver(
            forName: UIScreen.didDisconnectNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.detachRenderer()
                self?.refreshExternalScreens()
            }
        }
    }

    func refreshExternalScreens() {
        let extra = UIScreen.screens.dropFirst().first
        isExternalDisplayConnected = (extra != nil)
        if let extra {
            let bounds = extra.nativeBounds
            externalResolutionText = "\(Int(bounds.width)) × \(Int(bounds.height))"
        } else {
            externalResolutionText = "None"
        }
    }

    func attach(renderer: MetalFramebufferRenderer, preferredFPS: Int) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.session.role == .windowExternalDisplayNonInteractive }) else {
            return
        }
        let win = UIWindow(windowScene: scene)
        let root = UIHostingController(
            rootView: MetalFramebufferView(renderer: renderer, preferredFPS: preferredFPS)
                .ignoresSafeArea()
        )
        win.rootViewController = root
        win.isHidden = false
        self.externalWindow = win
    }

    func detachRenderer() {
        externalWindow?.isHidden = true
        externalWindow = nil
    }
}
#endif
