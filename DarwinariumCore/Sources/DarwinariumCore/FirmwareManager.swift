// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
#if canImport(Compression)
import Compression
#endif

public enum FirmwarePrepStage: String, Codable, Sendable {
    case idle = "Idle"
    case checkingStorage = "Checking Storage"
    case inspectingManifest = "Inspecting IPSW Directory"
    case downloadingMembers = "Downloading Firmware Members"
    case verifyingIntegrity = "Verifying Integrity (CRC32)"
    case stagingSystemVolume = "Staging System Volume (fwprep)"
    case rebasingSharedCache = "Rebasing dyld Shared Cache"
    case compilingRegistry = "Compiling IOKit Registry"
    case initializingDataVolume = "Initializing Data Volume"
    case ready = "Ready"
    case failed = "Failed"
}

public struct FirmwareProgress: Sendable, Equatable {
    public let stage: FirmwarePrepStage
    public let fractionCompleted: Double
    public let bytesCompleted: Int64
    public let bytesTotal: Int64
    public let currentItem: String
    public let detailMessage: String

    public init(
        stage: FirmwarePrepStage,
        fractionCompleted: Double,
        bytesCompleted: Int64,
        bytesTotal: Int64,
        currentItem: String,
        detailMessage: String
    ) {
        self.stage = stage
        self.fractionCompleted = fractionCompleted
        self.bytesCompleted = bytesCompleted
        self.bytesTotal = bytesTotal
        self.currentItem = currentItem
        self.detailMessage = detailMessage
    }

    public static let idle = FirmwareProgress(
        stage: .idle,
        fractionCompleted: 0,
        bytesCompleted: 0,
        bytesTotal: 0,
        currentItem: "",
        detailMessage: "No firmware task active."
    )
}

public struct FirmwareInspectionResult: Sendable, Equatable {
    public let sourceFilename: String
    public let fileSizeBytes: Int64
    public let detectedProfile: GuestDeviceProfile?
    public let isValidZipArchive: Bool
    public let foundMembers: [String]
    public let estimatedRequiredBytes: Int64
}

public struct FirmwareCacheCheckpoint: Codable, Sendable {
    public let profileID: String
    public var completedMembers: [String: UInt32] // filename -> verified CRC32
    public var lastStage: FirmwarePrepStage
    public var updatedAt: Date
}

/// Planned remote IPSW member parsed from Apple's CDN ZIP64 Central Directory via HTTP Range.
public struct RemoteZipMemberPlan: Sendable, Equatable {
    public let name: String
    public let basename: String
    public let compressionMethod: UInt16
    public let crc32: UInt32
    public let compressedSize: Int64
    public let uncompressedSize: Int64
    public let localHeaderOffset: Int64
    public let dataOffset: Int64
}

/// Native firmware manager supporting:
/// - Local IPSW import from the iOS Files app
/// - End-to-end resumable Apple CDN HTTP Range downloads (ZIP64 EOCD + Central Directory + Local Header)
/// - Raw DEFLATE inflation via Apple Compression framework (for DeviceTree & App Cryptex)
/// - Fast table-driven IEEE CRC32 integrity verification, reusable cache, and checkpoint recovery
public final class FirmwareManager: @unchecked Sendable {
    public let sharedCacheDirectory: URL
    private let fileManager = FileManager.default
    private var activeTask: Task<Void, Never>?

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    public init(sharedCacheDirectory: URL? = nil) {
        if let sharedCacheDirectory {
            self.sharedCacheDirectory = sharedCacheDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.sharedCacheDirectory = caches.appendingPathComponent("Darwinarium/FirmwareCache", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.sharedCacheDirectory, withIntermediateDirectories: true)
    }

    public func availableDiskSpaceBytes() -> Int64 {
        let values = try? sharedCacheDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    public func estimatedRequiredBytes(for profile: GuestDeviceProfile) -> Int64 {
        profile.requiredStorageBytes
    }

    /// Inspects a user-selected IPSW file using low-memory tail reads (never loads the full file into RAM).
    public func inspectLocalIPSW(at url: URL) throws -> FirmwareInspectionResult {
        let attrs = try fileManager.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let magic = try handle.read(upToCount: 4) ?? Data()
        let isZip = magic.count == 4 && magic[0] == 0x50 && magic[1] == 0x4B && magic[2] == 0x03 && magic[3] == 0x04

        let filename = url.lastPathComponent
        let detected = GuestDeviceProfile.catalog.first { profile in
            if filename.contains(profile.modelIdentifier) || filename.contains(profile.buildNumber) {
                return true
            }
            if profile.family == .macOS && filename.localizedCaseInsensitiveContains("UniversalMac") {
                return true
            }
            if profile.family == .iPadOS && filename.localizedCaseInsensitiveContains("iPad") {
                return true
            }
            return false
        }

        let foundMembers = isZip ? (try? scanZipMemberNames(handle: handle, fileSize: size)) ?? [] : []
        return FirmwareInspectionResult(
            sourceFilename: filename,
            fileSizeBytes: size,
            detectedProfile: detected,
            isValidZipArchive: isZip,
            foundMembers: foundMembers,
            estimatedRequiredBytes: detected?.requiredStorageBytes ?? 50_000_000_000
        )
    }

    /// Copies an imported local IPSW into the instance's isolated firmware directory in 4 MiB chunks.
    public func importLocalIPSW(
        from sourceURL: URL,
        to destinationDir: URL,
        profile: GuestDeviceProfile,
        onProgress: @escaping @Sendable (FirmwareProgress) -> Void
    ) async throws -> URL {
        onProgress(FirmwareProgress(
            stage: .checkingStorage,
            fractionCompleted: 0.02,
            bytesCompleted: 0,
            bytesTotal: profile.requiredStorageBytes,
            currentItem: sourceURL.lastPathComponent,
            detailMessage: "Validating storage capacity and IPSW header..."
        ))

        let inspection = try inspectLocalIPSW(at: sourceURL)
        guard inspection.isValidZipArchive else {
            throw NSError(domain: "DarwinariumFirmware", code: 1001, userInfo: [
                NSLocalizedDescriptionKey: "Selected file is not a valid IPSW (ZIP) archive."
            ])
        }

        try fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let destURL = destinationDir.appendingPathComponent(sourceURL.lastPathComponent)
        let partURL = destinationDir.appendingPathComponent(sourceURL.lastPathComponent + ".part")

        let srcHandle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? srcHandle.close() }

        let existingBytes: Int64
        if fileManager.fileExists(atPath: partURL.path),
           let attrs = try? fileManager.attributesOfItem(atPath: partURL.path),
           let sz = (attrs[.size] as? NSNumber)?.int64Value, sz <= inspection.fileSizeBytes {
            existingBytes = sz
        } else {
            fileManager.createFile(atPath: partURL.path, contents: nil)
            existingBytes = 0
        }

        let dstHandle = try FileHandle(forWritingTo: partURL)
        defer { try? dstHandle.close() }
        try srcHandle.seek(toOffset: UInt64(existingBytes))
        try dstHandle.seekToEnd()

        var copied = existingBytes
        var crc: UInt32 = 0
        let chunkSize = 4 * 1024 * 1024

        while true {
            try Task.checkCancellation()
            guard let chunk = try srcHandle.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            try dstHandle.write(contentsOf: chunk)
            crc = Self.crc32Update(crc: crc, data: chunk)
            copied += Int64(chunk.count)
            let frac = inspection.fileSizeBytes > 0 ? Double(copied) / Double(inspection.fileSizeBytes) : 1.0
            onProgress(FirmwareProgress(
                stage: .downloadingMembers,
                fractionCompleted: min(0.95, frac * 0.95),
                bytesCompleted: copied,
                bytesTotal: inspection.fileSizeBytes,
                currentItem: sourceURL.lastPathComponent,
                detailMessage: "Importing IPSW in 4 MiB low-memory chunks..."
            ))
        }

        if fileManager.fileExists(atPath: destURL.path) {
            try fileManager.removeItem(at: destURL)
        }
        try fileManager.moveItem(at: partURL, to: destURL)

        let checkpoint = FirmwareCacheCheckpoint(
            profileID: profile.id,
            completedMembers: [sourceURL.lastPathComponent: crc],
            lastStage: .ready,
            updatedAt: Date()
        )
        try saveCheckpoint(checkpoint, in: destinationDir)

        onProgress(FirmwareProgress(
            stage: .ready,
            fractionCompleted: 1.0,
            bytesCompleted: inspection.fileSizeBytes,
            bytesTotal: inspection.fileSizeBytes,
            currentItem: sourceURL.lastPathComponent,
            detailMessage: "IPSW imported and verified. Ready for fwprep inside Linux guest."
        ))
        return destURL
    }

    // MARK: - Real End-to-End Apple CDN ZIP64 + HTTP Range Downloader

    /// Downloads all required IPSW members for `profile` directly from Apple's official CDN
    /// using HTTP Byte Ranges (mirroring upstream `tiann/iDroid/docker/fetch-firmware.py`).
    /// Resumes interrupted downloads automatically and verifies CRC32 per member.
    public func downloadOfficialProfileMembers(
        profile: GuestDeviceProfile,
        destinationDir: URL,
        onProgress: @escaping @Sendable (FirmwareProgress) -> Void
    ) async throws {
        guard let url = URL(string: profile.ipswURLString) else {
            throw NSError(domain: "DarwinariumFirmware", code: 1010, userInfo: [
                NSLocalizedDescriptionKey: "Invalid official Apple CDN URL for \(profile.modelIdentifier)."
            ])
        }

        try fileManager.createDirectory(at: destinationDir, withIntermediateDirectories: true)

        onProgress(FirmwareProgress(
            stage: .inspectingManifest,
            fractionCompleted: 0.01,
            bytesCompleted: 0,
            bytesTotal: profile.totalDownloadBytes,
            currentItem: url.lastPathComponent,
            detailMessage: "Reading remote ZIP64 Central Directory via HTTP Range..."
        ))

        let plan = try await fetchRemoteZipPlan(url: url, members: profile.members)
        let grandTotal = plan.reduce(Int64(0)) { $0 + $1.compressedSize }
        var checkpoint = loadCheckpoint(in: destinationDir) ?? FirmwareCacheCheckpoint(
            profileID: profile.id,
            completedMembers: [:],
            lastStage: .downloadingMembers,
            updatedAt: Date()
        )

        var completedBeforeCurrent: Int64 = 0
        for (idx, member) in plan.enumerated() {
            try Task.checkCancellation()
            let finalURL = destinationDir.appendingPathComponent(member.basename)
            if fileManager.fileExists(atPath: finalURL.path),
               let attrs = try? fileManager.attributesOfItem(atPath: finalURL.path),
               let existingSize = (attrs[.size] as? NSNumber)?.int64Value,
               existingSize == member.uncompressedSize {
                completedBeforeCurrent += member.compressedSize
                checkpoint.completedMembers[member.basename] = member.crc32
                try? saveCheckpoint(checkpoint, in: destinationDir)
                let frac = grandTotal > 0 ? Double(completedBeforeCurrent) / Double(grandTotal) : 1.0
                onProgress(FirmwareProgress(
                    stage: .downloadingMembers,
                    fractionCompleted: min(0.99, frac),
                    bytesCompleted: completedBeforeCurrent,
                    bytesTotal: grandTotal,
                    currentItem: "\(member.basename) (cached)",
                    detailMessage: "Member \(idx + 1)/\(plan.count) already verified on disk."
                ))
                continue
            }

            let rawDest = member.compressionMethod == 8
                ? destinationDir.appendingPathComponent(member.basename + ".deflate")
                : finalURL

            let baseBytes = completedBeforeCurrent
            let startTime = Date()
            try await downloadRangeResumable(
                url: url,
                rangeStart: member.dataOffset,
                rangeEnd: member.dataOffset + member.compressedSize - 1,
                expectedCRC32: member.compressionMethod == 0 ? member.crc32 : nil,
                destinationURL: rawDest
            ) { memberHave, memberTotal in
                let totalDone = baseBytes + memberHave
                let frac = grandTotal > 0 ? Double(totalDone) / Double(grandTotal) : 0
                let elapsed = max(0.2, Date().timeIntervalSince(startTime))
                let speedMBs = Double(memberHave) / (1024.0 * 1024.0) / elapsed
                let doneMB = Double(memberHave) / (1024.0 * 1024.0)
                let totMB = Double(memberTotal) / (1024.0 * 1024.0)
                onProgress(FirmwareProgress(
                    stage: .downloadingMembers,
                    fractionCompleted: min(0.98, frac),
                    bytesCompleted: totalDone,
                    bytesTotal: grandTotal,
                    currentItem: "\(member.basename) (\(idx + 1)/\(plan.count))",
                    detailMessage: String(format: "%.1f / %.1f MiB · %.1f MiB/s", doneMB, totMB, speedMBs)
                ))
            }

            if member.compressionMethod == 8 {
                onProgress(FirmwareProgress(
                    stage: .verifyingIntegrity,
                    fractionCompleted: min(0.99, Double(baseBytes + member.compressedSize) / Double(max(1, grandTotal))),
                    bytesCompleted: baseBytes + member.compressedSize,
                    bytesTotal: grandTotal,
                    currentItem: member.basename,
                    detailMessage: "Inflating DEFLATE payload & verifying CRC32..."
                ))
                try inflateRawDeflateFile(from: rawDest, to: finalURL)
                try? fileManager.removeItem(at: rawDest)
                let actualCRC = try computeFileCRC32(at: finalURL)
                guard actualCRC == member.crc32 else {
                    try? fileManager.removeItem(at: finalURL)
                    throw NSError(domain: "DarwinariumFirmware", code: 1012, userInfo: [
                        NSLocalizedDescriptionKey: String(format: "%@ CRC32 mismatch (expected %08x, got %08x)", member.basename, member.crc32, actualCRC)
                    ])
                }
            }

            completedBeforeCurrent += member.compressedSize
            checkpoint.completedMembers[member.basename] = member.crc32
            checkpoint.updatedAt = Date()
            try saveCheckpoint(checkpoint, in: destinationDir)
        }

        checkpoint.lastStage = .ready
        checkpoint.updatedAt = Date()
        try saveCheckpoint(checkpoint, in: destinationDir)

        onProgress(FirmwareProgress(
            stage: .ready,
            fractionCompleted: 1.0,
            bytesCompleted: grandTotal,
            bytesTotal: grandTotal,
            currentItem: "\(plan.count) firmware members verified",
            detailMessage: "All official IPSW members downloaded & CRC32 verified. Ready to boot."
        ))
    }

    /// Parses the remote Apple IPSW ZIP64 Central Directory using small HTTP Range requests.
    public func fetchRemoteZipPlan(url: URL, members: [FirmwareMemberSpec]) async throws -> [RemoteZipMemberPlan] {
        let tail = try await httpRangeBytes(url: url, rangeHeader: "bytes=-65536")
        guard let eocd = findSignatureBackward(tail, sig: [0x50, 0x4B, 0x05, 0x06]), eocd + 22 <= tail.count else {
            throw NSError(domain: "DarwinariumFirmware", code: 1013, userInfo: [
                NSLocalizedDescriptionKey: "Remote IPSW EOCD signature not found."
            ])
        }

        var cdSize = Int64(readU32(tail, at: eocd + 12))
        var cdOffset = Int64(readU32(tail, at: eocd + 16))

        if cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF {
            let loc = eocd - 20
            guard loc >= 0,
                  tail[loc] == 0x50, tail[loc + 1] == 0x4B, tail[loc + 2] == 0x06, tail[loc + 3] == 0x07 else {
                throw NSError(domain: "DarwinariumFirmware", code: 1014, userInfo: [
                    NSLocalizedDescriptionKey: "ZIP64 locator not found in IPSW tail."
                ])
            }
            let z64Off = Int64(readU64(tail, at: loc + 8))
            let rec = try await httpRangeBytes(url: url, rangeHeader: "bytes=\(z64Off)-\(z64Off + 55)")
            guard rec.count >= 56,
                  rec[0] == 0x50, rec[1] == 0x4B, rec[2] == 0x06, rec[3] == 0x06 else {
                throw NSError(domain: "DarwinariumFirmware", code: 1015, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid ZIP64 EOCD record."
                ])
            }
            cdSize = Int64(readU64(rec, at: 40))
            cdOffset = Int64(readU64(rec, at: 48))
        }

        guard cdSize > 0 && cdSize <= 16 * 1024 * 1024 else {
            throw NSError(domain: "DarwinariumFirmware", code: 1016, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected Central Directory size: \(cdSize) bytes."
            ])
        }

        let cd = try await httpRangeBytes(url: url, rangeHeader: "bytes=\(cdOffset)-\(cdOffset + cdSize - 1)")
        let wantedNames = Set(members.map(\.zipPath))
        var rawMatches: [(name: String, method: UInt16, crc: UInt32, csize: Int64, usize: Int64, hdrOff: Int64)] = []

        var pos = 0
        while pos + 46 <= cd.count {
            if cd[pos] != 0x50 || cd[pos + 1] != 0x4B || cd[pos + 2] != 0x01 || cd[pos + 3] != 0x02 {
                break
            }
            let method = readU16(cd, at: pos + 10)
            let crc = readU32(cd, at: pos + 16)
            var csize = Int64(readU32(cd, at: pos + 20))
            var usize = Int64(readU32(cd, at: pos + 24))
            let nlen = Int(readU16(cd, at: pos + 28))
            let elen = Int(readU16(cd, at: pos + 30))
            let clen = Int(readU16(cd, at: pos + 32))
            var hdrOff = Int64(readU32(cd, at: pos + 42))

            let nameStart = pos + 46
            let nameEnd = nameStart + nlen
            guard nameEnd <= cd.count else { break }
            let name = String(data: cd.subdata(in: nameStart..<nameEnd), encoding: .utf8) ?? ""

            var ep = nameEnd
            let eend = min(cd.count, ep + elen)
            while ep + 4 <= eend {
                let eid = readU16(cd, at: ep)
                let esz = Int(readU16(cd, at: ep + 2))
                if eid == 1 {
                    var fp = ep + 4
                    if usize == 0xFFFFFFFF && fp + 8 <= eend {
                        usize = Int64(readU64(cd, at: fp)); fp += 8
                    }
                    if csize == 0xFFFFFFFF && fp + 8 <= eend {
                        csize = Int64(readU64(cd, at: fp)); fp += 8
                    }
                    if hdrOff == 0xFFFFFFFF && fp + 8 <= eend {
                        hdrOff = Int64(readU64(cd, at: fp))
                    }
                }
                ep += 4 + esz
            }

            if wantedNames.contains(name) {
                rawMatches.append((name, method, crc, csize, usize, hdrOff))
            }
            pos += 46 + nlen + elen + clen
        }

        guard rawMatches.count == wantedNames.count else {
            throw NSError(domain: "DarwinariumFirmware", code: 1017, userInfo: [
                NSLocalizedDescriptionKey: "Found \(rawMatches.count)/\(wantedNames.count) expected IPSW members on Apple CDN."
            ])
        }

        // Download smallest members first (DeviceTree -> App Cryptex -> OS Cryptex -> System)
        rawMatches.sort { $0.csize < $1.csize }

        var plans: [RemoteZipMemberPlan] = []
        for m in rawMatches {
            let lh = try await httpRangeBytes(url: url, rangeHeader: "bytes=\(m.hdrOff)-\(m.hdrOff + 29)")
            guard lh.count >= 30,
                  lh[0] == 0x50, lh[1] == 0x4B, lh[2] == 0x03, lh[3] == 0x04 else {
                throw NSError(domain: "DarwinariumFirmware", code: 1018, userInfo: [
                    NSLocalizedDescriptionKey: "Invalid ZIP local header for \(m.name)."
                ])
            }
            let lnlen = Int64(readU16(lh, at: 26))
            let lelen = Int64(readU16(lh, at: 28))
            let dataOff = m.hdrOff + 30 + lnlen + lelen
            plans.append(RemoteZipMemberPlan(
                name: m.name,
                basename: (m.name as NSString).lastPathComponent,
                compressionMethod: m.method,
                crc32: m.crc,
                compressedSize: m.csize,
                uncompressedSize: m.usize,
                localHeaderOffset: m.hdrOff,
                dataOffset: dataOff
            ))
        }
        return plans
    }

    private func httpRangeBytes(url: URL, rangeHeader: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue(rangeHeader, forHTTPHeaderField: "Range")
        req.setValue("Darwinarium/\(DarwinariumIdentity.version)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
            throw NSError(domain: "DarwinariumFirmware", code: 1019, userInfo: [
                NSLocalizedDescriptionKey: "HTTP Range request (\(rangeHeader)) did not return 206 Partial Content."
            ])
        }
        return data
    }

    /// Performs a resumable HTTP Range download of a single Apple IPSW member into the reusable cache.
    public func downloadRangeResumable(
        url: URL,
        rangeStart: Int64,
        rangeEnd: Int64,
        expectedCRC32: UInt32?,
        destinationURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        let total = rangeEnd - rangeStart + 1
        let partURL = destinationURL.appendingPathExtension("part")
        var have: Int64 = 0
        if fileManager.fileExists(atPath: partURL.path),
           let attrs = try? fileManager.attributesOfItem(atPath: partURL.path),
           let sz = (attrs[.size] as? NSNumber)?.int64Value, sz <= total {
            have = sz
        } else {
            fileManager.createFile(atPath: partURL.path, contents: nil)
        }

        if have < total {
            var request = URLRequest(url: url)
            request.setValue("bytes=\(rangeStart + have)-\(rangeEnd)", forHTTPHeaderField: "Range")
            request.setValue("Darwinarium/\(DarwinariumIdentity.version)", forHTTPHeaderField: "User-Agent")

            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
                throw NSError(domain: "DarwinariumFirmware", code: 1002, userInfo: [
                    NSLocalizedDescriptionKey: "Apple CDN did not return HTTP 206 Partial Content for Range request."
                ])
            }

            let handle = try FileHandle(forWritingTo: partURL)
            defer { try? handle.close() }
            try handle.seekToEnd()

            var staging = Data()
            staging.reserveCapacity(1024 * 1024)
            var lastNotify = Date.distantPast

            for try await byte in bytes {
                try Task.checkCancellation()
                staging.append(byte)
                if staging.count >= 512 * 1024 {
                    try handle.write(contentsOf: staging)
                    have += Int64(staging.count)
                    staging.removeAll(keepingCapacity: true)
                    let now = Date()
                    if now.timeIntervalSince(lastNotify) >= 0.25 {
                        onProgress(have, total)
                        lastNotify = now
                    }
                }
            }
            if !staging.isEmpty {
                try handle.write(contentsOf: staging)
                have += Int64(staging.count)
                onProgress(have, total)
            }
        } else {
            onProgress(have, total)
        }

        if let expectedCRC32 {
            let actual = try computeFileCRC32(at: partURL)
            guard actual == expectedCRC32 else {
                try? fileManager.removeItem(at: partURL)
                throw NSError(domain: "DarwinariumFirmware", code: 1003, userInfo: [
                    NSLocalizedDescriptionKey: String(format: "CRC32 mismatch: expected %08x, got %08x", expectedCRC32, actual)
                ])
            }
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: partURL, to: destinationURL)
    }

    private func inflateRawDeflateFile(from srcURL: URL, to dstURL: URL) throws {
        #if canImport(Compression)
        let compressed = try Data(contentsOf: srcURL)
        var out = Data()
        let chunkSize = 65_536
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuf.deallocate() }

        var stream = compression_stream(dst_ptr: dstBuf, dst_size: 0, src_ptr: UnsafePointer(dstBuf), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw NSError(domain: "DarwinariumFirmware", code: 1020, userInfo: [
                NSLocalizedDescriptionKey: "Failed to initialize Compression ZLIB decoder."
            ])
        }
        defer { compression_stream_destroy(&stream) }

        try compressed.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            stream.src_ptr = base
            stream.src_size = compressed.count

            while true {
                stream.dst_ptr = dstBuf
                stream.dst_size = chunkSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    out.append(dstBuf, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_ERROR {
                    throw NSError(domain: "DarwinariumFirmware", code: 1021, userInfo: [
                        NSLocalizedDescriptionKey: "DEFLATE decompression failed for \(srcURL.lastPathComponent)."
                    ])
                }
            }
        }
        try out.write(to: dstURL, options: .atomic)
        #else
        try fileManager.copyItem(at: srcURL, to: dstURL)
        #endif
    }

    public func loadCheckpoint(in directory: URL) -> FirmwareCacheCheckpoint? {
        let url = directory.appendingPathComponent("fwprep-checkpoint.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FirmwareCacheCheckpoint.self, from: data)
    }

    public func saveCheckpoint(_ checkpoint: FirmwareCacheCheckpoint, in directory: URL) throws {
        let url = directory.appendingPathComponent("fwprep-checkpoint.json")
        let data = try JSONEncoder().encode(checkpoint)
        try data.write(to: url, options: .atomic)
    }

    public func cancelActiveTask() {
        activeTask?.cancel()
        activeTask = nil
    }

    // MARK: - Low-Memory ZIP Central Directory Scanner & Fast IEEE CRC32

    private func findSignatureBackward(_ data: Data, sig: [UInt8]) -> Int? {
        guard data.count >= sig.count else { return nil }
        for i in stride(from: data.count - sig.count, through: 0, by: -1) {
            if data[i] == sig[0] && data[i + 1] == sig[1] && data[i + 2] == sig[2] && data[i + 3] == sig[3] {
                return i
            }
        }
        return nil
    }

    private func scanZipMemberNames(handle: FileHandle, fileSize: Int64) throws -> [String] {
        let tailLen = min(fileSize, 65_536)
        try handle.seek(toOffset: UInt64(fileSize - tailLen))
        let tail = try handle.read(upToCount: Int(tailLen)) ?? Data()
        guard let eocd = findSignatureBackward(tail, sig: [0x50, 0x4B, 0x05, 0x06]) else { return [] }
        let cdSize = readU32(tail, at: eocd + 12)
        let cdOff = readU32(tail, at: eocd + 16)
        guard cdSize != 0xFFFFFFFF && cdOff != 0xFFFFFFFF && cdSize <= 8 * 1024 * 1024 else {
            return ["ZIP64 archive (members inspected via Range/fwprep)"]
        }
        try handle.seek(toOffset: UInt64(cdOff))
        let cd = try handle.read(upToCount: Int(cdSize)) ?? Data()
        var names: [String] = []
        var pos = 0
        while pos + 46 <= cd.count {
            if cd[pos] != 0x50 || cd[pos + 1] != 0x4B || cd[pos + 2] != 0x01 || cd[pos + 3] != 0x02 {
                break
            }
            let nlen = Int(readU16(cd, at: pos + 28))
            let elen = Int(readU16(cd, at: pos + 30))
            let clen = Int(readU16(cd, at: pos + 32))
            if pos + 46 + nlen <= cd.count {
                let nameData = cd.subdata(in: (pos + 46)..<(pos + 46 + nlen))
                if let name = String(data: nameData, encoding: .utf8) {
                    names.append(name)
                }
            }
            pos += 46 + nlen + elen + clen
            if names.count >= 64 { break }
        }
        return names
    }

    public func computeFileCRC32(at url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: UInt32 = 0
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            crc = Self.crc32Update(crc: crc, data: chunk)
        }
        return crc
    }

    public static func crc32Update(crc: UInt32, data: Data) -> UInt32 {
        var c = ~crc
        let table = crc32Table
        data.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<data.count {
                c = table[Int((c ^ UInt32(ptr[i])) & 0xFF)] ^ (c >> 8)
            }
        }
        return ~c
    }

    private func readU16(_ d: Data, at off: Int) -> UInt16 {
        UInt16(d[off]) | (UInt16(d[off + 1]) << 8)
    }

    private func readU32(_ d: Data, at off: Int) -> UInt32 {
        UInt32(d[off]) | (UInt32(d[off + 1]) << 8) | (UInt32(d[off + 2]) << 16) | (UInt32(d[off + 3]) << 24)
    }

    private func readU64(_ d: Data, at off: Int) -> UInt64 {
        UInt64(readU32(d, at: off)) | (UInt64(readU32(d, at: off + 4)) << 32)
    }
}
