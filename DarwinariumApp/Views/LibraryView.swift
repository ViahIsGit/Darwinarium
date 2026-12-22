// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import DarwinariumCore
#if canImport(UIKit)
import UIKit
#endif

/// Home Library screen showing independent iOS, macOS, and iPadOS guest instances
/// with OLED black aesthetic, #8B5CF6 Nebula accents, Liquid Glass cards, and live status.
struct LibraryView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var showingCreateSheet = false
    @State private var configuringInstance: GuestInstance?
    @State private var firmwareInstance: GuestInstance?
    @State private var showingDiagnostics = false

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                DarwinariumTheme.backdrop(for: colorScheme)
                    .ignoresSafeArea()
                if colorScheme == .dark {
                    DarwinariumTheme.nebulaGlow
                        .ignoresSafeArea()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerSummaryCard

                        if appState.instances.isEmpty {
                            emptyLibraryCard
                        } else {
                            LazyVStack(spacing: 14) {
                                ForEach(appState.instances) { instance in
                                    instanceCard(for: instance)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle(DarwinariumIdentity.appName)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingDiagnostics = true
                    } label: {
                        Image(systemName: "waveform.path.ecg")
                    }
                    .accessibilityLabel("Diagnostics Center")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        DarwinariumTheme.triggerHaptic(.light)
                        showingCreateSheet = true
                    } label: {
                        Label("New Instance", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingCreateSheet) {
                CreateInstanceView()
                    .environmentObject(appState)
            }
            .sheet(item: $configuringInstance) { instance in
                InstanceConfigView(instance: instance)
                    .environmentObject(appState)
            }
            .sheet(item: $firmwareInstance) { instance in
                FirmwareManagerView(instance: instance)
                    .environmentObject(appState)
            }
            .sheet(isPresented: $showingDiagnostics) {
                DiagnosticsCenterView()
                    .environmentObject(appState)
            }
            .fullScreenCover(isPresented: $appState.isSessionPresented) {
                GuestSessionView()
                    .environmentObject(appState)
            }
        }
    }

    private var headerSummaryCard: some View {
        let availBytes = MemoryBudgetValidator.currentProcessAvailableBytes()
        let physBytes = MemoryBudgetValidator.currentPhysicalRAMBytes()
        let jit = appState.jitProbe
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sparkles")
                    .foregroundStyle(DarwinariumTheme.accentPurple)
                Text("\(DarwinariumIdentity.version) · \(DarwinariumIdentity.codename)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DarwinariumTheme.accentPurple)
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(jit.jitAvailable ? DarwinariumTheme.statusGreen : DarwinariumTheme.statusAmber)
                        .frame(width: 7, height: 7)
                    Text(jit.jitAvailable ? "JIT Ativo" : "No-JIT (TCI)")
                        .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background((jit.jitAvailable ? DarwinariumTheme.statusGreen : DarwinariumTheme.statusAmber).opacity(0.18), in: Capsule())
                .foregroundStyle(jit.jitAvailable ? DarwinariumTheme.statusGreen : DarwinariumTheme.statusAmber)
            }
            Text("Guest OS Library")
                .font(.title3.weight(.bold))
            Text("Runs real iOS, macOS, and iPadOS userspaces via Backend B (Embedded QEMU ARM64 TCI/JIT + Linux + ikernel).")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Label(
                    "RAM Avail: \(Self.byteFormatter.string(fromByteCount: Int64(availBytes))) / \(Self.byteFormatter.string(fromByteCount: Int64(physBytes)))",
                    systemImage: "memorychip"
                )
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                Spacer()
                Text("PID \(jit.pid)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                if !jit.jitAvailable {
                    Button {
                        appState.requestStikDebugJIT()
                    } label: {
                        Label("Ativar JIT (StikDebug)", systemImage: "bolt.shield")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(DarwinariumTheme.accentPurple)
                } else {
                    Button {
                        appState.refreshJITStatus()
                    } label: {
                        Label("JIT Verificado (\(jit.hexFlagsString))", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(DarwinariumTheme.statusGreen)
                }

                Button {
                    appState.launchProbeSelfTest()
                } label: {
                    Label("Testar Linux + ikernel (P3)", systemImage: "terminal.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(DarwinariumTheme.accentPurple)
            }
        }
        .padding(16)
        .nebulaGlassCard(cornerRadius: 20)
    }

    private var emptyLibraryCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up")
                .font(.largeTitle)
                .foregroundStyle(DarwinariumTheme.accentPurple)
            Text("No Guest Systems Configured")
                .font(.headline)
            Text("Tap + to create an isolated iOS, macOS, or iPadOS instance.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .nebulaGlassCard(cornerRadius: 20)
    }

    private func instanceCard(for instance: GuestInstance) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                screenshotThumbnail(for: instance)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(instance.name)
                            .font(.headline)
                            .lineLimit(1)
                        Spacer()
                        statusBadge(for: instance.state)
                    }
                    Text("\(instance.family.displayName) \(instance.osVersion) (\(instance.buildNumber))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(DarwinariumTheme.accentPurple)
                    Text("Model: \(instance.modelIdentifier) · \(instance.resolution.width)×\(instance.resolution.height)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Label(
                            instance.lastBootedAt.map { $0.formatted(.relative(presentation: .named)) } ?? "Never booted",
                            systemImage: "clock"
                        )
                        Label(
                            Self.byteFormatter.string(fromByteCount: instance.occupiedBytes),
                            systemImage: "internaldrive"
                        )
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button {
                    appState.launch(instance: instance)
                } label: {
                    Label("Iniciar", systemImage: "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(DarwinariumTheme.accentPurple)

                Button {
                    DarwinariumTheme.triggerHaptic(.light)
                    firmwareInstance = instance
                } label: {
                    Label("Firmware", systemImage: "arrow.down.doc")
                        .font(.subheadline.weight(.medium))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)

                Button {
                    DarwinariumTheme.triggerHaptic(.light)
                    configuringInstance = instance
                } label: {
                    Label("Configurar", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.medium))
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .nebulaGlassCard(cornerRadius: 20, interactive: true)
        .contextMenu {
            Button(role: .destructive) {
                appState.deleteInstance(instance)
            } label: {
                Label("Delete Instance", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func screenshotThumbnail(for instance: GuestInstance) -> some View {
        let shotURL = appState.store.screenshotURL(for: instance.id)
        #if canImport(UIKit)
        if let img = UIImage(contentsOfFile: shotURL.path) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 68, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.15), lineWidth: 0.75)
                )
        } else {
            placeholderThumbnail(for: instance)
        }
        #else
        placeholderThumbnail(for: instance)
        #endif
    }

    private func placeholderThumbnail(for instance: GuestInstance) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DarwinariumTheme.accentPurple.opacity(0.14))
            VStack(spacing: 4) {
                Image(systemName: instance.family.sfSymbol)
                    .font(.title2)
                    .foregroundStyle(DarwinariumTheme.accentPurple)
                Text(instance.family.displayName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 68, height: 84)
    }

    private func statusBadge(for state: InstanceLifecycleState) -> some View {
        let color: Color = {
            switch state {
            case .running: return DarwinariumTheme.statusGreen
            case .booting, .preparingFirmware, .paused, .suspended: return DarwinariumTheme.statusAmber
            case .error: return DarwinariumTheme.statusRed
            case .firmwareRequired, .stopped: return .secondary
            }
        }()
        return Text(state.rawValue)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}
