// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Manages isolated on-disk storage for each guest instance, completely separated
/// from the host iPhone's personal files and from other Darwinarium instances.
public final class InstanceStore: @unchecked Sendable {
    public let baseDirectory: URL
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let queue = DispatchQueue(label: "space.dksocial.darwinarium.instancestore")

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = appSupport.appendingPathComponent("Darwinarium/Instances", isDirectory: true)
        }
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
        try? fileManager.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    public func instanceDirectory(for id: UUID) -> URL {
        baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public func configURL(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("config.json")
    }

    public func firmwareDirectory(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("firmware", isDirectory: true)
    }

    public func diskImageURL(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("guest-rootfs.img")
    }

    public func logsDirectory(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("logs", isDirectory: true)
    }

    public func ipaInboxDirectory(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("ipa-inbox", isDirectory: true)
    }

    public func screenshotURL(for id: UUID) -> URL {
        instanceDirectory(for: id).appendingPathComponent("last_session.png")
    }

    public func loadAll() -> [GuestInstance] {
        queue.sync {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: baseDirectory,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

            var results: [GuestInstance] = []
            for dir in contents {
                let cfg = dir.appendingPathComponent("config.json")
                if let data = try? Data(contentsOf: cfg),
                   var instance = try? decoder.decode(GuestInstance.self, from: data) {
                    instance.occupiedBytes = Self.directorySize(at: dir)
                    let shot = dir.appendingPathComponent("last_session.png")
                    if fileManager.fileExists(atPath: shot.path) {
                        instance.lastScreenshotRelativePath = "last_session.png"
                    }
                    results.append(instance)
                }
            }
            return results.sorted { $0.createdAt > $1.createdAt }
        }
    }

    @discardableResult
    public func save(_ instance: GuestInstance) throws -> GuestInstance {
        try queue.sync {
            let dir = instanceDirectory(for: instance.id)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: firmwareDirectory(for: instance.id), withIntermediateDirectories: true)
            try fileManager.createDirectory(at: logsDirectory(for: instance.id), withIntermediateDirectories: true)
            try fileManager.createDirectory(at: ipaInboxDirectory(for: instance.id), withIntermediateDirectories: true)

            var updated = instance
            updated.occupiedBytes = Self.directorySize(at: dir)
            let data = try encoder.encode(updated)
            try data.write(to: configURL(for: instance.id), options: .atomic)
            return updated
        }
    }

    public func delete(id: UUID) throws {
        try queue.sync {
            let dir = instanceDirectory(for: id)
            if fileManager.fileExists(atPath: dir.path) {
                try fileManager.removeItem(at: dir)
            }
        }
    }

    /// Stages an unencrypted third-party .ipa into the guest iOS instance's isolated inbox.
    public func stageIPA(from sourceURL: URL, for instanceID: UUID) throws -> URL {
        try queue.sync {
            let inbox = ipaInboxDirectory(for: instanceID)
            try fileManager.createDirectory(at: inbox, withIntermediateDirectories: true)
            let dest = inbox.appendingPathComponent(sourceURL.lastPathComponent)
            if fileManager.fileExists(atPath: dest.path) {
                try fileManager.removeItem(at: dest)
            }
            try fileManager.copyItem(at: sourceURL, to: dest)
            return dest
        }
    }

    public static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
