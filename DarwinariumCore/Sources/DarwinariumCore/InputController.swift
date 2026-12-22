// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// USB HID Usage IDs (Page 0x07 Keyboard, Page 0x0C Consumer) used by iDroid HostLink.
public enum HIDKeyUsage: UInt32, CaseIterable, Sendable, Identifiable {
    case escape = 0x29
    case tab = 0x2B
    case returnKey = 0x28
    case deleteBackspace = 0x2A
    case space = 0x2C
    case leftControl = 0xE0
    case leftShift = 0xE1
    case leftOption = 0xE2
    case leftCommand = 0xE3
    case arrowRight = 0x4F
    case arrowLeft = 0x50
    case arrowDown = 0x51
    case arrowUp = 0x52
    case keyA = 0x04
    case keyC = 0x06
    case keyQ = 0x14
    case keyS = 0x16
    case keyV = 0x19
    case keyW = 0x1A
    case keyX = 0x1B
    case keyZ = 0x1D

    public var id: UInt32 { rawValue }
}

public enum VirtualHardwareButton: String, CaseIterable, Sendable, Identifiable {
    case home = "Home"
    case power = "Power"
    case volumeUp = "Vol +"
    case volumeDown = "Vol -"
    case muteSwitch = "Silent"

    public var id: String { rawValue }

    /// (HID Usage Page, HID Usage) matching iDroid backboardd digitizer & button mapping.
    public var hidMapping: (page: UInt32, usage: UInt32) {
        switch self {
        case .home:       return (0x0C, 0x40) // Menu / Home
        case .power:      return (0x0C, 0x30) // Power
        case .volumeUp:   return (0x0C, 0xE9) // Volume Increment
        case .volumeDown: return (0x0C, 0xEA) // Volume Decrement
        case .muteSwitch: return (0x0C, 0xE2) // Mute
        }
    }

    public var sfSymbol: String {
        switch self {
        case .home: return "house.circle"
        case .power: return "power"
        case .volumeUp: return "speaker.plus"
        case .volumeDown: return "speaker.minus"
        case .muteSwitch: return "bell.slash"
        }
    }
}

/// Manages macOS trackpad cursor position, drag-and-drop state, sticky modifiers,
/// and iOS multitouch/hardware button translation into HostLink packets.
public final class GuestInputController: @unchecked Sendable {
    public var macInputMode: MacTouchInputMode = .trackpad
    public private(set) var cursorNormalizedX: Float = 0.5
    public private(set) var cursorNormalizedY: Float = 0.5
    public private(set) var activeModifiers: Set<HIDKeyUsage> = []
    public private(set) var isDragging: Bool = false

    private let sendHandler: @Sendable (Data) -> Void

    public init(sendHandler: @escaping @Sendable (Data) -> Void) {
        self.sendHandler = sendHandler
    }

    // MARK: - iOS / iPadOS Direct Multitouch

    public func sendTouch(finger: UInt32, phase: UInt32, normalizedX: Float, normalizedY: Float) {
        let clampedX = min(max(normalizedX, 0), 1)
        let clampedY = min(max(normalizedY, 0), 1)
        sendHandler(HostLinkEncoder.touch(finger: finger, phase: phase, x: clampedX, y: clampedY))
    }

    public func pressHardwareButton(_ button: VirtualHardwareButton, down: Bool) {
        let map = button.hidMapping
        sendHandler(HostLinkEncoder.hardwareButton(hidPage: map.page, hidUsage: map.usage, down: down))
    }

    // MARK: - macOS Trackpad & Cursor Control

    public func moveTrackpad(deltaX: Float, deltaY: Float, sensitivity: Float = 1.35) {
        cursorNormalizedX = min(max(cursorNormalizedX + deltaX * sensitivity, 0), 1)
        cursorNormalizedY = min(max(cursorNormalizedY + deltaY * sensitivity, 0), 1)
        let buttons: UInt32 = isDragging ? 1 : 0
        sendHandler(HostLinkEncoder.pointer(buttons: buttons, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
    }

    public func setPointerPosition(normalizedX: Float, normalizedY: Float, buttons: UInt32 = 0) {
        cursorNormalizedX = min(max(normalizedX, 0), 1)
        cursorNormalizedY = min(max(normalizedY, 0), 1)
        sendHandler(HostLinkEncoder.pointer(buttons: buttons, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
    }

    public func performPrimaryClick(at normalizedPoint: (Float, Float)? = nil) {
        if let pt = normalizedPoint, macInputMode != .trackpad {
            cursorNormalizedX = min(max(pt.0, 0), 1)
            cursorNormalizedY = min(max(pt.1, 0), 1)
        }
        sendHandler(HostLinkEncoder.pointer(buttons: 1, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
        sendHandler(HostLinkEncoder.pointer(buttons: 0, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
    }

    public func performSecondaryClick(at normalizedPoint: (Float, Float)? = nil) {
        if let pt = normalizedPoint, macInputMode != .trackpad {
            cursorNormalizedX = min(max(pt.0, 0), 1)
            cursorNormalizedY = min(max(pt.1, 0), 1)
        }
        sendHandler(HostLinkEncoder.pointer(buttons: 2, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
        sendHandler(HostLinkEncoder.pointer(buttons: 0, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
    }

    public func setDragActive(_ active: Bool) {
        isDragging = active
        sendHandler(HostLinkEncoder.pointer(buttons: active ? 1 : 0, absolute: true, x: cursorNormalizedX, y: cursorNormalizedY))
    }

    public func scrollTwoFingers(deltaY: Float, deltaX: Float) {
        sendHandler(HostLinkEncoder.scroll(dy: deltaY, dx: deltaX))
    }

    public func sendExternalMouse(buttons: UInt32, dx: Float, dy: Float, wheelH: Float, wheelV: Float) {
        sendHandler(HostLinkEncoder.mouseReport(slot: 0, buttons: buttons, dx: dx, dy: dy, wheelH: wheelH, wheelV: wheelV))
    }

    // MARK: - Keyboard & Sticky Modifier Bar (Command, Option, Control, Shift, Esc, Tab)

    public func toggleModifier(_ modifier: HIDKeyUsage) {
        if activeModifiers.contains(modifier) {
            activeModifiers.remove(modifier)
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: modifier.rawValue, down: false))
        } else {
            activeModifiers.insert(modifier)
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: modifier.rawValue, down: true))
        }
    }

    public func sendKeyTap(_ usage: HIDKeyUsage, releaseStickyModifiers: Bool = true) {
        sendHandler(HostLinkEncoder.keyboardKey(hidUsage: usage.rawValue, down: true))
        sendHandler(HostLinkEncoder.keyboardKey(hidUsage: usage.rawValue, down: false))
        if releaseStickyModifiers && !activeModifiers.isEmpty {
            for mod in activeModifiers {
                sendHandler(HostLinkEncoder.keyboardKey(hidUsage: mod.rawValue, down: false))
            }
            activeModifiers.removeAll()
        }
    }

    public func sendShortcut(modifiers: [HIDKeyUsage], key: HIDKeyUsage) {
        for m in modifiers {
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: m.rawValue, down: true))
        }
        sendHandler(HostLinkEncoder.keyboardKey(hidUsage: key.rawValue, down: true))
        sendHandler(HostLinkEncoder.keyboardKey(hidUsage: key.rawValue, down: false))
        for m in modifiers.reversed() {
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: m.rawValue, down: false))
        }
    }

    public func sendHIDKey(usage: UInt32, down: Bool) {
        sendHandler(HostLinkEncoder.keyboardKey(hidUsage: usage, down: down))
    }

    /// Maps basic printable ASCII characters from iOS software keyboard into USB HID key taps.
    public func sendASCIIText(_ text: String) {
        for scalar in text.unicodeScalars {
            guard let (usage, shift) = Self.asciiToHID(scalar.value) else { continue }
            if shift {
                sendHandler(HostLinkEncoder.keyboardKey(hidUsage: HIDKeyUsage.leftShift.rawValue, down: true))
            }
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: usage, down: true))
            sendHandler(HostLinkEncoder.keyboardKey(hidUsage: usage, down: false))
            if shift {
                sendHandler(HostLinkEncoder.keyboardKey(hidUsage: HIDKeyUsage.leftShift.rawValue, down: false))
            }
        }
    }

    public static func asciiToHID(_ v: UInt32) -> (usage: UInt32, shift: Bool)? {
        switch v {
        case 97...122: return (0x04 + (v - 97), false) // a-z
        case 65...90:  return (0x04 + (v - 65), true)  // A-Z
        case 49...57:  return (0x1E + (v - 49), false) // 1-9
        case 48:       return (0x27, false)            // 0
        case 10, 13:   return (0x28, false)            // Return
        case 9:        return (0x2B, false)            // Tab
        case 32:       return (0x2C, false)            // Space
        case 45:       return (0x2D, false)            // -
        case 61:       return (0x2E, false)            // =
        case 47:       return (0x38, false)            // /
        case 46:       return (0x37, false)            // .
        case 44:       return (0x36, false)            // ,
        default:       return nil
        }
    }
}
