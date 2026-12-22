// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Darwinarium ("Nebula" by DKLabs) visual design system:
/// Pure OLED black backdrop in dark mode, clean adaptive light mode,
/// signature violet #8B5CF6 accent, native iOS 27 Liquid Glass surfaces, and tactile haptics.
enum DarwinariumTheme {
    static let accentPurple = Color(red: 0.545, green: 0.361, blue: 0.965) // #8B5CF6
    static let accentPurpleBright = Color(red: 0.655, green: 0.545, blue: 0.980)
    static let oledBlack = Color.black
    static let darkSurface = Color(red: 0.06, green: 0.06, blue: 0.08)
    static let darkElevated = Color(red: 0.10, green: 0.10, blue: 0.13)

    static let statusGreen = Color(red: 0.133, green: 0.773, blue: 0.369)
    static let statusAmber = Color(red: 0.961, green: 0.620, blue: 0.043)
    static let statusRed = Color(red: 0.937, green: 0.267, blue: 0.267)

    static func backdrop(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? oledBlack : Color(uiColor: .systemGroupedBackground)
    }

    static func cardFill(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? darkSurface : Color(uiColor: .secondarySystemGroupedBackground)
    }

    static func cardBorder(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static var nebulaGlow: RadialGradient {
        RadialGradient(
            colors: [accentPurple.opacity(0.22), Color.clear],
            center: .top,
            startRadius: 12,
            endRadius: 380
        )
    }

    static func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        #if canImport(UIKit)
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.impactOccurred()
        #endif
    }
}

struct NebulaGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 20
    var interactive: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .background(DarwinariumTheme.cardFill(for: colorScheme).opacity(0.72), in: shape)
                .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
                .overlay(shape.strokeBorder(DarwinariumTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
        } else {
            content
                .background(DarwinariumTheme.cardFill(for: colorScheme), in: shape)
                .overlay(shape.strokeBorder(DarwinariumTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
        }
        #else
        content
            .background(DarwinariumTheme.cardFill(for: colorScheme), in: shape)
            .overlay(shape.strokeBorder(DarwinariumTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
        #endif
    }
}

struct NebulaGlassCapsuleModifier: ViewModifier {
    var interactive: Bool = true

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        }
        #else
        content
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        #endif
    }
}

extension View {
    func nebulaGlassCard(cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        modifier(NebulaGlassCardModifier(cornerRadius: cornerRadius, interactive: interactive))
    }

    func nebulaGlassCapsule(interactive: Bool = true) -> some View {
        modifier(NebulaGlassCapsuleModifier(interactive: interactive))
    }
}
