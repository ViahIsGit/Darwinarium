// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers
import DarwinariumCore

struct InstanceConfigView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @Environment(\.dismiss) private var dismiss

    @State private var draft: GuestInstance
    @State private var showingIPAImporter = false
    @State private var ipaImportStatus: String?

    init(instance: GuestInstance) {
        _draft = State(initialValue: instance)
    }

    private var budgetCheck: MemoryBudgetEvaluation {
        MemoryBudgetValidator.evaluate(
            requestedRAMMiB: draft.memoryMiB,
            requestedVCPUs: draft.vcpuCount,
            executionMode: draft.executionMode
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Identity") {
                    TextField("Name", text: $draft.name)
                    LabeledContent("System", value: "\(draft.family.displayName) \(draft.osVersion) (\(draft.buildNumber))")
                    LabeledContent("Model", value: draft.modelIdentifier)
                }

                Section("Execution Backend") {
                    Picker("Engine", selection: $draft.backend) {
                        ForEach(ExecutionBackendKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    Text(draft.backend.technicalSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Picker("CPU Mode", selection: $draft.executionMode) {
                        ForEach(CPUExecutionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                }

                Section("Resources & Performance") {
                    Toggle("Auto Memory Selection (Jetsam-Safe)", isOn: $draft.autoMemorySelection)
                    if !draft.autoMemorySelection {
                        Stepper("VM RAM: \(draft.memoryMiB) MiB", value: $draft.memoryMiB, in: 1024...4096, step: 256)
                    }
                    Stepper("vCPUs: \(draft.vcpuCount)", value: $draft.vcpuCount, in: 1...4)
                    Picker("Resolution", selection: $draft.resolution) {
                        ForEach(ResolutionPreset.presets(for: draft.family)) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    Toggle("Dynamic Thermal Resolution Scaling", isOn: $draft.dynamicResolutionEnabled)
                    Stepper("Target FPS Cap: \(draft.targetFPS)", value: $draft.targetFPS, in: 15...60, step: 5)
                    Text(budgetCheck.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Peripherals & Connectivity") {
                    Toggle("VirtIO Network (NAT)", isOn: $draft.enableNetwork)
                    Toggle("Guest Audio (AVAudioEngine)", isOn: $draft.enableAudio)

                    if draft.family == .macOS {
                        Picker("macOS Touch Input", selection: $draft.macInputMode) {
                            ForEach(MacTouchInputMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                    }
                }

                if draft.family == .iOS || draft.family == .iPadOS {
                    Section("Guest App Installation (Unencrypted IPA)") {
                        Button {
                            showingIPAImporter = true
                        } label: {
                            Label("Import Unencrypted .ipa to Guest Inbox", systemImage: "square.and.arrow.down")
                        }
                        if let ipaImportStatus {
                            Text(ipaImportStatus)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Configure Instance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        appState.updateInstance(draft)
                        DarwinariumTheme.triggerHaptic(.light)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .fileImporter(
                isPresented: $showingIPAImporter,
                allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .archive]
            ) { result in
                switch result {
                case .success(let url):
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let staged = try appState.store.stageIPA(from: url, for: draft.id)
                        ipaImportStatus = "Staged \(staged.lastPathComponent) into isolated guest inbox."
                    } catch {
                        ipaImportStatus = "Import failed: \(error.localizedDescription)"
                    }
                case .failure(let err):
                    ipaImportStatus = "Import cancelled: \(err.localizedDescription)"
                }
            }
        }
    }
}
