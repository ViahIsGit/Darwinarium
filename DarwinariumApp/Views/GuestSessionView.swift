// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import DarwinariumCore
#if canImport(GameController)
import GameController
#endif

/// Full-screen guest OS viewport presenting the live Metal framebuffer, macOS trackpad/cursor/
/// modifier bar controls, iOS multitouch & virtual hardware buttons, Liquid Glass floating menu,
/// performance HUD, and non-blocking boot progress overlay with instant Logs/Abort access.
struct GuestSessionView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @State private var showFloatingMenu = false
    @State private var showPerformanceHUD = false
    @State private var showVirtualKeyboard = false
    @State private var showControlsSheet = false
    @State private var showConsoleSheet = false
    @State private var showHardwareButtons = false
    @State private var keyboardDraft = ""
    @State private var viewportScale: CGFloat = 1.0
    @State private var viewportOffset: CGSize = .zero
    @State private var screenshotToast: String?
    @State private var isDraggingCursor = false

    private var instance: GuestInstance? { appState.activeInstance }
    private var isMacGuest: Bool { instance?.family == .macOS }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Live Metal Framebuffer Surface (only real frames from HostLink 'IDFB')
            GeometryReader { geo in
                #if canImport(UIKit)
                MetalFramebufferView(
                    renderer: appState.renderer,
                    preferredFPS: appState.telemetry.effectiveFPSCap
                )
                .scaleEffect(viewportScale)
                .offset(viewportOffset)
                .contentShape(Rectangle())
                .gesture(primaryInputGesture(in: geo.size))
                .simultaneousGesture(pinchZoomGesture)
                #endif
            }
            .ignoresSafeArea()

            // Never-stuck boot / serial overlay: stays visible until the first real framebuffer arrives
            if appState.activeBootStage != .ready || appState.telemetry.framesPresented == 0 {
                bootDiagnosticOverlay
            }

            // Live Performance HUD
            if showPerformanceHUD {
                VStack {
                    HStack {
                        performanceHUDBadge
                        Spacer()
                    }
                    .padding(.top, 52)
                    .padding(.horizontal, 14)
                    Spacer()
                }
            }

            // macOS Modifier Bar (Command, Option, Control, Shift, Escape, Tab + Drag toggle)
            if isMacGuest && appState.activeBootStage == .ready && appState.telemetry.framesPresented > 0 {
                VStack {
                    Spacer()
                    macModifierBar
                        .padding(.bottom, showVirtualKeyboard ? 60 : 18)
                }
            }

            // iOS / iPadOS Virtual Hardware Buttons Drawer
            if !isMacGuest && showHardwareButtons {
                VStack {
                    Spacer()
                    iosHardwareButtonsBar
                        .padding(.bottom, 74)
                }
            }

            // Software Keyboard Input Bridge
            if showVirtualKeyboard {
                VStack {
                    Spacer()
                    virtualKeyboardBar
                }
            }

            // Screenshot confirmation toast
            if let screenshotToast {
                VStack {
                    Text(screenshotToast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .nebulaGlassCapsule()
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Floating Liquid Glass Control Pill & Expanded Menu
            VStack {
                HStack {
                    Spacer()
                    floatingControlPill
                }
                .padding(.top, 52)
                .padding(.trailing, 14)

                if showFloatingMenu {
                    HStack {
                        Spacer()
                        floatingGlassMenu
                    }
                    .padding(.trailing, 14)
                    .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
                }
                Spacer()
            }
        }
        .statusBarHidden(true)
        .onAppear {
            registerHardwarePeripherals()
        }
        .sheet(isPresented: $showConsoleSheet) {
            DiagnosticsCenterView()
                .environmentObject(appState)
        }
        .sheet(isPresented: $showControlsSheet) {
            if let inst = instance {
                InstanceConfigView(instance: inst)
                    .environmentObject(appState)
            }
        }
    }

    // MARK: - Never-Stuck Boot Progress Overlay

    private var bootDiagnosticOverlay: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if appState.activeBootStage == .failed || appState.activeBootStage == .stalled {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(DarwinariumTheme.statusRed)
                } else if appState.activeBootStage == .ready {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(DarwinariumTheme.statusGreen)
                } else {
                    ProgressView()
                        .tint(DarwinariumTheme.accentPurple)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(instance?.name ?? "Darwinarium Guest")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(appState.activeBootStage.rawValue)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(
                            appState.activeBootStage == .failed || appState.activeBootStage == .stalled
                                ? DarwinariumTheme.statusRed
                                : DarwinariumTheme.accentPurpleBright
                        )
                }
                Spacer()
            }

            // Live tail of serial / ikernel logs so user is NEVER trapped on a blank spinner
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(appState.liveLogs.suffix(12)) { entry in
                        Text("[\(entry.category.rawValue)] \(entry.message)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(entry.category == .error ? DarwinariumTheme.statusRed : Color.white.opacity(0.82))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 170)
            .padding(10)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    showConsoleSheet = true
                } label: {
                    Label("Abrir Console & Logs", systemImage: "terminal")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(DarwinariumTheme.accentPurple)

                Button(role: .destructive) {
                    appState.shutdownActiveSession(reason: "Aborted by user during boot stage \(appState.activeBootStage.rawValue)")
                } label: {
                    Label("Interromper", systemImage: "xmark.octagon.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(DarwinariumTheme.statusRed)
            }
        }
        .padding(18)
        .frame(maxWidth: 460)
        .nebulaGlassCard(cornerRadius: 24)
        .padding(.horizontal, 20)
    }

    // MARK: - Liquid Glass Floating Menu (All 10 Phase 6 Actions)

    private var floatingControlPill: some View {
        Button {
            DarwinariumTheme.triggerHaptic(.light)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                showFloatingMenu.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(appState.activeLifecycleState == .running ? DarwinariumTheme.statusGreen : DarwinariumTheme.statusAmber)
                    .frame(width: 8, height: 8)
                Image(systemName: showFloatingMenu ? "xmark" : "ellipsis.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .nebulaGlassCapsule(interactive: true)
        }
    }

    private var floatingGlassMenu: some View {
        VStack(alignment: .leading, spacing: 6) {
            menuRow("Pausar", symbol: "pause.fill") {
                appState.activeSession?.pause()
            }
            menuRow("Continuar", symbol: "play.fill") {
                appState.activeSession?.resume()
            }
            menuRow("Reiniciar", symbol: "arrow.clockwise") {
                if let inst = instance {
                    appState.shutdownActiveSession(reason: "Restarting guest")
                    appState.launch(instance: inst)
                }
            }
            menuRow("Desligar", symbol: "power", destructive: true) {
                appState.shutdownActiveSession(reason: "User shutdown")
            }
            Divider().background(Color.white.opacity(0.15))
            menuRow("Alternar teclado", symbol: "keyboard") {
                showVirtualKeyboard.toggle()
            }
            menuRow("Configurar controles", symbol: "gamecontroller") {
                if !isMacGuest {
                    showHardwareButtons.toggle()
                } else {
                    showControlsSheet = true
                }
            }
            menuRow("Capturar tela", symbol: "camera.viewfinder") {
                let ok = appState.captureCurrentScreenshot()
                withAnimation {
                    screenshotToast = ok ? "Captura real salva na biblioteca" : "Nenhum framebuffer recebido ainda"
                }
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    await MainActor.run { withAnimation { screenshotToast = nil } }
                }
            }
            menuRow("Exibir desempenho", symbol: "gauge.with.dots.needle.67percent") {
                showPerformanceHUD.toggle()
            }
            menuRow("Abrir console", symbol: "terminal") {
                showConsoleSheet = true
            }
            Divider().background(Color.white.opacity(0.15))
            menuRow("Voltar à biblioteca", symbol: "square.grid.2x2") {
                appState.suspendForBackground()
                appState.isSessionPresented = false
            }
        }
        .padding(12)
        .frame(width: 230)
        .nebulaGlassCard(cornerRadius: 20, interactive: true)
    }

    private func menuRow(_ title: String, symbol: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            DarwinariumTheme.triggerHaptic(.light)
            withAnimation { showFloatingMenu = false }
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .frame(width: 18)
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            .foregroundStyle(destructive ? DarwinariumTheme.statusRed : .white)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
        }
    }

    // MARK: - macOS Modifier Bar & iOS Virtual Hardware Buttons

    private var macModifierBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                modifierChip("⌘", usage: .leftCommand)
                modifierChip("⌥", usage: .leftOption)
                modifierChip("⌃", usage: .leftControl)
                modifierChip("⇧", usage: .leftShift)
                tapChip("Esc", usage: .escape)
                tapChip("Tab", usage: .tab)
                Button {
                    isDraggingCursor.toggle()
                    appState.activeSession?.input.setDragActive(isDraggingCursor)
                } label: {
                    Label(isDraggingCursor ? "Soltar" : "Arrastar", systemImage: "hand.draw")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isDraggingCursor ? DarwinariumTheme.accentPurple : Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
                Button {
                    appState.activeSession?.input.performSecondaryClick()
                } label: {
                    Text("Clique Dir.")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .nebulaGlassCapsule(interactive: true)
        .padding(.horizontal, 12)
    }

    private func modifierChip(_ title: String, usage: HIDKeyUsage) -> some View {
        let active = appState.activeSession?.input.activeModifiers.contains(usage) ?? false
        return Button {
            DarwinariumTheme.triggerHaptic(.light)
            appState.activeSession?.input.toggleModifier(usage)
        } label: {
            Text(title)
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? DarwinariumTheme.accentPurple : Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private func tapChip(_ title: String, usage: HIDKeyUsage) -> some View {
        Button {
            DarwinariumTheme.triggerHaptic(.light)
            appState.activeSession?.input.sendKeyTap(usage)
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(.white)
        }
    }

    private var iosHardwareButtonsBar: some View {
        HStack(spacing: 12) {
            ForEach(VirtualHardwareButton.allCases) { btn in
                Button {
                    DarwinariumTheme.triggerHaptic(.medium)
                    appState.activeSession?.input.pressHardwareButton(btn, down: true)
                    appState.activeSession?.input.pressHardwareButton(btn, down: false)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: btn.sfSymbol)
                            .font(.system(size: 16))
                        Text(btn.rawValue)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .nebulaGlassCapsule(interactive: true)
    }

    private var virtualKeyboardBar: some View {
        HStack(spacing: 8) {
            TextField("Type to send HID keys...", text: $keyboardDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    appState.activeSession?.input.sendASCIIText(keyboardDraft + "\n")
                    keyboardDraft = ""
                }
            Button("Send") {
                appState.activeSession?.input.sendASCIIText(keyboardDraft)
                keyboardDraft = ""
            }
            .buttonStyle(.borderedProminent)
            .tint(DarwinariumTheme.accentPurple)
        }
        .padding(10)
        .background(.ultraThinMaterial)
    }

    private var performanceHUDBadge: some View {
        let t = appState.telemetry
        let ramMB = Double(t.residentRAMBytes) / 1_048_576.0
        let availMB = Double(t.processAvailableRAMBytes) / 1_048_576.0
        return VStack(alignment: .leading, spacing: 2) {
            Text(String(format: "FPS %.1f  ·  RAM %.0f MiB (Avail %.0f MiB)", t.measuredFPS, ramMB, availMB))
            Text("Thermal: \(t.thermalLevel.rawValue)  ·  Stage: \(appState.activeBootStage.rawValue)")
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .nebulaGlassCard(cornerRadius: 12)
    }

    // MARK: - Touch, Trackpad & External Keyboard/Mouse Wiring

    private func primaryInputGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let session = appState.activeSession else { return }
                let nx = Float(value.location.x / max(size.width, 1))
                let ny = Float(value.location.y / max(size.height, 1))
                if isMacGuest && session.input.macInputMode == .trackpad {
                    let dx = Float(value.translation.width / max(size.width, 1)) * 0.12
                    let dy = Float(value.translation.height / max(size.height, 1)) * 0.12
                    session.input.moveTrackpad(deltaX: dx, deltaY: dy)
                } else if isMacGuest {
                    session.input.setPointerPosition(normalizedX: nx, normalizedY: ny, buttons: 1)
                } else {
                    let phase: UInt32 = value.translation == .zero ? 0 : 1
                    session.input.sendTouch(finger: 0, phase: phase, normalizedX: nx, normalizedY: ny)
                }
            }
            .onEnded { value in
                guard let session = appState.activeSession else { return }
                let nx = Float(value.location.x / max(size.width, 1))
                let ny = Float(value.location.y / max(size.height, 1))
                if isMacGuest {
                    if abs(value.translation.width) < 6 && abs(value.translation.height) < 6 {
                        session.input.performPrimaryClick(at: (nx, ny))
                    } else if session.input.macInputMode != .trackpad {
                        session.input.setPointerPosition(normalizedX: nx, normalizedY: ny, buttons: 0)
                    }
                } else {
                    session.input.sendTouch(finger: 0, phase: 2, normalizedX: nx, normalizedY: ny)
                }
            }
    }

    private var pinchZoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                viewportScale = min(max(scale, 1.0), 3.0)
            }
    }

    private func registerHardwarePeripherals() {
        #if canImport(GameController)
        let inputController = appState.activeSession?.input
        if let keyboard = GCKeyboard.coalesced?.keyboardInput {
            keyboard.keyChangedHandler = { _, _, keyCode, pressed in
                inputController?.sendHIDKey(usage: UInt32(keyCode.rawValue), down: pressed)
            }
        }
        if let mouse = GCMouse.current?.mouseInput {
            mouse.mouseMovedHandler = { _, dx, dy in
                inputController?.sendExternalMouse(buttons: 0, dx: dx, dy: -dy, wheelH: 0, wheelV: 0)
            }
            mouse.leftButton.pressedChangedHandler = { _, _, pressed in
                inputController?.sendExternalMouse(buttons: pressed ? 1 : 0, dx: 0, dy: 0, wheelH: 0, wheelV: 0)
            }
            mouse.rightButton?.pressedChangedHandler = { _, _, pressed in
                inputController?.sendExternalMouse(buttons: pressed ? 2 : 0, dx: 0, dy: 0, wheelH: 0, wheelV: 0)
            }
            mouse.scroll.valueChangedHandler = { _, xVal, yVal in
                inputController?.scrollTwoFingers(deltaY: yVal, deltaX: xVal)
            }
        }
        #endif
    }
}
