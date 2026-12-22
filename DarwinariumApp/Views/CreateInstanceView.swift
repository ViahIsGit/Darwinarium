// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import DarwinariumCore

struct CreateInstanceView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFamily: GuestOSFamily = .iOS
    @State private var name: String = "iOS 27.2.1 Guest"
    @State private var memoryMiB: Int = 2048
    @State private var vcpus: Int = 2
    @State private var executionMode: CPUExecutionMode = .tciNoJIT
    @State private var selectedResolution: ResolutionPreset = ResolutionPreset.defaultPreset(for: .iOS)

    private var profile: GuestDeviceProfile {
        GuestDeviceProfile.defaultProfile(for: selectedFamily)
    }

    private var budgetEvaluation: MemoryBudgetEvaluation {
        MemoryBudgetValidator.evaluate(
            requestedRAMMiB: memoryMiB,
            requestedVCPUs: vcpus,
            executionMode: executionMode
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Guest Operating System") {
                    Picker("System", selection: $selectedFamily) {
                        ForEach(GuestOSFamily.allCases) { family in
                            Label(family.displayName, systemImage: family.sfSymbol).tag(family)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedFamily) { _, newFamily in
                        let p = GuestDeviceProfile.defaultProfile(for: newFamily)
                        name = "\(p.marketingName) — \(p.family.displayName) \(p.osVersion)"
                        memoryMiB = MemoryBudgetValidator.automaticRAMMiB(for: newFamily, executionMode: executionMode)
                        selectedResolution = p.defaultResolution
                    }

                    TextField("Instance Name", text: $name)
                    LabeledContent("Target Model", value: "\(profile.marketingName) (\(profile.modelIdentifier))")
                    LabeledContent("Upstream Build", value: "\(profile.osVersion) (\(profile.buildNumber))")
                }

                Section("Execution & Hardware") {
                    Picker("CPU Engine", selection: $executionMode) {
                        ForEach(CPUExecutionMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    Stepper("Memory: \(memoryMiB) MiB", value: $memoryMiB, in: 1024...4096, step: 256)
                    Stepper("vCPUs: \(vcpus)", value: $vcpus, in: 1...4)

                    Picker("Resolution", selection: $selectedResolution) {
                        ForEach(ResolutionPreset.presets(for: selectedFamily)) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: budgetEvaluation.allowed ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(budgetEvaluation.allowed ? DarwinariumTheme.statusGreen : DarwinariumTheme.statusAmber)
                        Text(budgetEvaluation.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("New Guest Instance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let instance = GuestInstance(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? profile.marketingName : name,
                            profile: profile,
                            memoryMiB: budgetEvaluation.allowed ? budgetEvaluation.approvedVMRAMMiB : memoryMiB,
                            vcpuCount: budgetEvaluation.allowed ? budgetEvaluation.approvedVCPUs : vcpus,
                            resolution: selectedResolution,
                            executionMode: executionMode
                        )
                        appState.createInstance(instance)
                        DarwinariumTheme.triggerHaptic(.medium)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
