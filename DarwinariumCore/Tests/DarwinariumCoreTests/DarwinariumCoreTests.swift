// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import DarwinariumCore
import CDarwinariumBridge

final class DarwinariumCoreTests: XCTestCase {
    func testIdentityAndTrademarkSeparation() {
        XCTAssertEqual(DarwinariumIdentity.appName, "Darwinarium")
        XCTAssertEqual(DarwinariumIdentity.developer, "DKLabs")
        XCTAssertEqual(DarwinariumIdentity.version, "0.1.0-alpha")
        XCTAssertEqual(DarwinariumIdentity.codename, "Nebula")
        XCTAssertEqual(DarwinariumIdentity.bundleIdentifier, "space.dksocial.darwinarium")
        XCTAssertFalse(DarwinariumIdentity.bundleIdentifier.contains("idroid"))
    }

    func testMemoryBudgetGuardsAgainstOverAllocation() {
        let eval = MemoryBudgetValidator.evaluate(
            requestedRAMMiB: 6144,
            requestedVCPUs: 6,
            executionMode: .tciNoJIT,
            physicalRAMBytes: 8 * 1024 * 1024 * 1024,
            processAvailableBytes: 3200 * 1024 * 1024
        )
        XCTAssertTrue(eval.allowed)
        XCTAssertLessThanOrEqual(eval.approvedVMRAMMiB, 2688)
        XCTAssertEqual(eval.approvedVCPUs, 4)

        let lowEval = MemoryBudgetValidator.evaluate(
            requestedRAMMiB: 2048,
            requestedVCPUs: 2,
            executionMode: .tciNoJIT,
            physicalRAMBytes: 8 * 1024 * 1024 * 1024,
            processAvailableBytes: 600 * 1024 * 1024
        )
        XCTAssertFalse(lowEval.allowed)
    }

    func testHostLinkStreamDecoderRoundTrip() {
        let decoder = HostLinkStreamDecoder()
        var frame = Data([
            0x49, 0x44, 0x46, 0x42, // 'IDFB'
            0x02, 0x00, 0x00, 0x00, // width = 2
            0x02, 0x00, 0x00, 0x00, // height = 2
            0x01, 0x00, 0x00, 0x00  // seq = 1
        ])
        frame.append(Data(repeating: 0xAB, count: 16))

        let packets = decoder.append(frame)
        XCTAssertEqual(packets.count, 1)
        if case .framebuffer(let fb) = packets[0] {
            XCTAssertEqual(fb.width, 2)
            XCTAssertEqual(fb.height, 2)
            XCTAssertEqual(fb.sequence, 1)
            XCTAssertEqual(fb.rgbaPixels.count, 16)
        } else {
            XCTFail("Expected framebuffer packet")
        }
    }

    func testInstanceStoreIsolationAndPersistence() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("darwinarium-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = InstanceStore(baseDirectory: tmp)

        let ios = GuestInstance(name: "Test iOS", profile: .iPhone14)
        let mac = GuestInstance(name: "Test macOS", profile: .macBookAirM1)
        try store.save(ios)
        try store.save(mac)

        let loaded = store.loadAll()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertNotEqual(store.instanceDirectory(for: ios.id), store.instanceDirectory(for: mac.id))
        XCTAssertNotEqual(store.diskImageURL(for: ios.id), store.diskImageURL(for: mac.id))
    }

    func testDiagnosticsBootStageProgressionAndZipExport() throws {
        let diag = DiagnosticsEngine()
        diag.resetForNewBoot(backend: .embeddedLinuxQEMU, jitState: .disabledNoJIT)
        diag.append(category: .linuxSerial, message: "Linux version 6.8.0-arm64")
        XCTAssertEqual(diag.currentBootStage, .linuxKernel)
        diag.append(category: .linuxSerial, message: "[DARWINARIUM:STAGE=LINUX_INIT]")
        XCTAssertEqual(diag.currentBootStage, .linuxInit)
        diag.append(category: .ikernel, message: "[DARWINARIUM:STAGE=IKERNEL]")
        XCTAssertEqual(diag.currentBootStage, .ikernelStart)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("darwinarium-diag-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let zipURL = try diag.exportZipArchive(to: tmp, instance: nil, telemetry: .idle)
        let zipData = try Data(contentsOf: zipURL)
        XCTAssertEqual(zipData.prefix(4), Data([0x50, 0x4B, 0x03, 0x04]))
    }

    func testCRC32KnownVector() {
        let data = Data("123456789".utf8)
        let crc = FirmwareManager.crc32Update(crc: 0, data: data)
        XCTAssertEqual(crc, 0xCBF43926)
    }

    func testJITProbeAndStikDebugURL() {
        let probe = JITProbeSnapshot.current()
        XCTAssertGreaterThan(probe.pid, 0)
        XCTAssertFalse(probe.summary.isEmpty)
        let url = StikDebugURLBuilder.enableJITURL(bundleIdentifier: "space.dksocial.darwinarium", pid: 4242)
        XCTAssertEqual(
            url?.absoluteString,
            "stikdebug://enable-jit?bundle-id=space.dksocial.darwinarium&pid=4242&script-name=universal.js"
        )
    }
}
