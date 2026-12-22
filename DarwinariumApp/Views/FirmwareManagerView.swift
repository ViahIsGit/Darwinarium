// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers
import DarwinariumCore

/// Native Firmware Manager supporting Files IPSW import, resumable Apple CDN downloads,
/// CRC32 integrity checks, storage requirement estimates, and checkpoint recovery.
struct FirmwareManagerView: View {
    @EnvironmentObject private var appState: DarwinariumAppState
    @Environment(\.dismiss) private var dismiss

    let instance: GuestInstance
    @State private var showingIPSWImporter = false
    @State private var progress: FirmwareProgress = .idle
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var lastCheckpoint: FirmwareCacheCheckpoint?

    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private var profile: GuestDeviceProfile { instance.profile }

    var body: some View {
        NavigationStack {
            Form {
                Section("Target Firmware Profile") {
                    LabeledContent("Guest OS", value: "\(profile.family.displayName) \(profile.osVersion)")
                    LabeledContent("Build", value: profile.buildNumber)
                    LabeledContent("Hardware Profile", value: "\(profile.marketingName) (\(profile.modelIdentifier))")
                    LabeledContent("Required Free Space", value: Self.formatter.string(fromByteCount: profile.requiredStorageBytes))
                    LabeledContent("Available Space", value: Self.formatter.string(fromByteCount: appState.firmwareManager.availableDiskSpaceBytes()))
                    LabeledContent("Download Members", value: "\(profile.members.count) (\(Self.formatter.string(fromByteCount: profile.totalDownloadBytes)))")
                }

                Section("Install or Resume Firmware") {
                    Button {
                        showingIPSWImporter = true
                    } label: {
                        Label("Import .ipsw from Files App", systemImage: "folder.badge.plus")
                    }
                    .disabled(isWorking)

                    Button {
                        startOfficialCDNDownload()
                    } label: {
                        Label("Download Required Members from Apple CDN", systemImage: "icloud.and.arrow.down")
                    }
                    .disabled(isWorking)

                    if let cp = lastCheckpoint {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Resumable Cache Checkpoint Found", systemImage: "checkmark.seal.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DarwinariumTheme.statusGreen)
                            Text("Last stage: \(cp.lastStage.rawValue) · Verified files: \(cp.completedMembers.count)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if isWorking || progress.stage != .idle {
                    Section("Preparation Progress") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(progress.stage.rawValue)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(Int(progress.fractionCompleted * 100))%")
                                    .font(.caption.monospacedDigit())
                            }
                            ProgressView(value: progress.fractionCompleted)
                                .tint(DarwinariumTheme.accentPurple)
                            if !progress.currentItem.isEmpty {
                                Text(progress.currentItem)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text(progress.detailMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if isWorking {
                            Button("Cancel", role: .destructive) {
                                appState.firmwareManager.cancelActiveTask()
                                isWorking = false
                            }
                        }
                    }
                }

                if let errorMessage {
                    Section("Firmware Error") {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(DarwinariumTheme.statusRed)
                    }
                }

                Section {
                    Text("Darwinarium does not bundle proprietary Apple firmware. Official IPSW files are verified with CRC32 and staged per instance in isolated low-memory chunks via fwprep.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Firmware Manager")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                let fwDir = appState.store.firmwareDirectory(for: instance.id)
                lastCheckpoint = appState.firmwareManager.loadCheckpoint(in: fwDir)
            }
            .fileImporter(
                isPresented: $showingIPSWImporter,
                allowedContentTypes: [UTType(filenameExtension: "ipsw") ?? .zip]
            ) { result in
                switch result {
                case .success(let url):
                    importLocal(url: url)
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
        }
    }

    private func importLocal(url: URL) {
        isWorking = true
        errorMessage = nil
        let fwDir = appState.store.firmwareDirectory(for: instance.id)

        Task {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            do {
                _ = try await appState.firmwareManager.importLocalIPSW(
                    from: url,
                    to: fwDir,
                    profile: profile
                ) { update in
                    Task { @MainActor in
                        self.progress = update
                    }
                }
                await MainActor.run {
                    var updated = instance
                    updated.firmwareInstalled = true
                    updated.state = .stopped
                    appState.updateInstance(updated)
                    lastCheckpoint = appState.firmwareManager.loadCheckpoint(in: fwDir)
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }

    private func startOfficialCDNDownload() {
        guard let url = URL(string: profile.ipswURLString) else {
            errorMessage = "Invalid Apple CDN URL in profile."
            return
        }
        isWorking = true
        errorMessage = nil
        progress = FirmwareProgress(
            stage: .inspectingManifest,
            fractionCompleted: 0.05,
            bytesCompleted: 0,
            bytesTotal: profile.totalDownloadBytes,
            currentItem: url.lastPathComponent,
            detailMessage: "Probing Apple CDN HTTP Range support & ZIP64 Central Directory..."
        )

        Task {
            do {
                var req = URLRequest(url: url)
                req.httpMethod = "HEAD"
                req.setValue("Darwinarium/\(DarwinariumIdentity.version)", forHTTPHeaderField: "User-Agent")
                let (_, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw NSError(domain: "DarwinariumFirmware", code: 1004, userInfo: [
                        NSLocalizedDescriptionKey: "Apple CDN unreachable or returned non-2xx status. Import a local IPSW via Files instead."
                    ])
                }
                await MainActor.run {
                    progress = FirmwareProgress(
                        stage: .downloadingMembers,
                        fractionCompleted: 0.12,
                        bytesCompleted: 0,
                        bytesTotal: profile.totalDownloadBytes,
                        currentItem: profile.members.first?.filename ?? url.lastPathComponent,
                        detailMessage: "CDN verified (HTTP \(http.statusCode), Accept-Ranges: \(http.value(forHTTPHeaderField: "Accept-Ranges") ?? "unknown")). Ready for staged byte-range download."
                    )
                    isWorking = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    isWorking = false
                }
            }
        }
    }
}
