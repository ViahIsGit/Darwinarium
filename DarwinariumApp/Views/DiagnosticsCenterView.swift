// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import DarwinariumCore

/// Full Diagnostics Center: Boot logs, Linux serial console (with command input),
/// ikernel logs, boot stage, RAM/Available/Thermal/FPS/Backend/JIT metrics,
/// firmware errors, last exit reason, and TXT / ZIP export.
struct DiagnosticsCenterView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: DiagnosticLogCategory? = nil
    @State private var serialCommand = ""
    @State private var exportedURL: URL?
    @State private var exportError: String?

    private var diagnostics: DiagnosticsEngine? { appState.activeSession?.diagnostics }

    private var filteredEntries: [DiagnosticLogEntry] {
        let source = appState.liveLogs
        guard let selectedFilter else { return source }
        return source.filter { $0.category == selectedFilter }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Runtime & Live JIT Status") {
                    let jit = appState.jitProbe
                    LabeledContent("App Version", value: DarwinariumIdentity.fullDisplayVersion)
                    LabeledContent("Backend", value: diagnostics?.activeBackend.displayName ?? ExecutionBackendKind.embeddedLinuxQEMU.displayName)
                    LabeledContent("JIT Status", value: jit.jitAvailable ? "Active (Legitimate JIT)" : "No-JIT (Threaded TCI)")
                    LabeledContent("PID / csops Flags", value: "\(jit.pid) · \(jit.hexFlagsString)")
                    LabeledContent("CS_DEBUGGED / P_TRACED / MAP_JIT", value: "\(jit.csDebugged ? "YES" : "NO") / \(jit.pTraced ? "YES" : "NO") / \(jit.mapJITOK ? "YES" : "NO")")
                    LabeledContent("Last Boot Stage", value: appState.activeBootStage.rawValue)
                    LabeledContent("Last Exit Reason", value: diagnostics?.lastExitReason ?? appState.activeInstance?.lastExitReason ?? "None")

                    HStack(spacing: 10) {
                        Button {
                            appState.refreshJITStatus()
                            DarwinariumTheme.triggerHaptic(.light)
                        } label: {
                            Label("Reverificar JIT", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            appState.requestStikDebugJIT()
                        } label: {
                            Label("Ativar via StikDebug", systemImage: "bolt.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DarwinariumTheme.accentPurple)
                    }
                }

                Section("Host Telemetry (Real)") {
                    let t = appState.telemetry
                    let avail = MemoryBudgetValidator.currentProcessAvailableBytes()
                    let phys = MemoryBudgetValidator.currentPhysicalRAMBytes()
                    LabeledContent("Process Resident RAM", value: String(format: "%.1f MiB", Double(t.residentRAMBytes) / 1_048_576.0))
                    LabeledContent("Process Available RAM", value: String(format: "%.1f MiB", Double(avail) / 1_048_576.0))
                    LabeledContent("Device Physical RAM", value: String(format: "%.2f GiB", Double(phys) / 1_073_741_824.0))
                    LabeledContent("Thermal State", value: t.thermalLevel.rawValue)
                    LabeledContent("Memory Pressure", value: t.memoryPressure.rawValue)
                    LabeledContent("Real Measured FPS", value: String(format: "%.1f fps (%llu frames)", t.measuredFPS, t.framesPresented))
                }

                Section("Backend A (Darwin Native) Audit") {
                    let report = DarwinNativeFeasibilityReport.stockIOS27
                    LabeledContent("Shared ARM64 ISA", value: report.sharedARM64Architecture ? "Yes" : "No")
                    LabeledContent("Seccomp Syscall Trap", value: report.hasSeccompEquivalent ? "Available" : "Unavailable on XNU")
                    LabeledContent("Sandbox fork()", value: report.allowsForkInSandbox ? "Allowed" : "Blocked by iOS Sandbox")
                    LabeledContent("Slide-0 Shared Cache Exec", value: report.allowsUnsignedSlide0SharedCache ? "Allowed" : "Blocked by AMFI/TXM")
                    LabeledContent("Recommended Engine", value: report.recommendedBackend.displayName)
                }

                if let fwErrors = diagnostics?.firmwareErrors, !fwErrors.isEmpty {
                    Section("Firmware Errors") {
                        ForEach(fwErrors, id: \.self) { err in
                            Text(err)
                                .font(.caption.monospaced())
                                .foregroundStyle(DarwinariumTheme.statusRed)
                        }
                    }
                }

                Section("Export Diagnostics Report") {
                    HStack(spacing: 12) {
                        Button {
                            exportReport(asZip: false)
                        } label: {
                            Label("Export TXT", systemImage: "doc.text")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            exportReport(asZip: true)
                        } label: {
                            Label("Export ZIP", systemImage: "doc.zipper")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DarwinariumTheme.accentPurple)
                    }

                    if let exportedURL {
                        ShareLink(item: exportedURL) {
                            Label("Share \(exportedURL.lastPathComponent)", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let exportError {
                        Text(exportError)
                            .font(.caption)
                            .foregroundStyle(DarwinariumTheme.statusRed)
                    }
                }

                Section("Boot, Linux Serial & ikernel Logs") {
                    Picker("Category", selection: $selectedFilter) {
                        Text("All").tag(Optional<DiagnosticLogCategory>.none)
                        ForEach(DiagnosticLogCategory.allCases, id: \.self) { cat in
                            Text(cat.rawValue).tag(Optional(cat))
                        }
                    }
                    .pickerStyle(.segmented)

                    if filteredEntries.isEmpty {
                        Text("No log lines captured yet. Launch a guest instance to stream live Linux serial and ikernel logs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredEntries.suffix(200)) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("[\(entry.category.rawValue)] \(entry.message)")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(entry.category == .error ? DarwinariumTheme.statusRed : .primary)
                                    .textSelection(.enabled)
                            }
                        }
                    }

                    if appState.activeSession != nil {
                        HStack {
                            TextField("Send Linux serial command...", text: $serialCommand)
                                .font(.system(size: 12, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Send") {
                                guard !serialCommand.isEmpty else { return }
                                appState.activeSession?.sendSerialCommand(serialCommand)
                                serialCommand = ""
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DarwinariumTheme.accentPurple)
                        }
                    }
                }
            }
            .navigationTitle("Diagnostics Center")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func exportReport(asZip: Bool) {
        let engine = diagnostics ?? DiagnosticsEngine()
        let outDir = FileManager.default.temporaryDirectory.appendingPathComponent("DarwinariumExports", isDirectory: true)
        do {
            exportedURL = asZip
                ? try engine.exportZipArchive(to: outDir, instance: appState.activeInstance, telemetry: appState.telemetry)
                : try engine.exportTextReport(to: outDir, instance: appState.activeInstance, telemetry: appState.telemetry)
            exportError = nil
            DarwinariumTheme.triggerHaptic(.light)
        } catch {
            exportError = error.localizedDescription
        }
    }
}
