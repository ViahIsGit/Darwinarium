// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import CDarwinariumBridge
#if canImport(Network)
import Network
#endif

public struct FramebufferPacket: Sendable {
    public let width: Int
    public let height: Int
    public let sequence: UInt32
    public let rgbaPixels: Data
}

public struct HardwareCursorImage: Sendable {
    public let width: Int
    public let height: Int
    public let sequence: UInt32
    public let rgbaPixels: Data
}

public struct HardwareCursorState: Sendable, Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let panelWidth: Int
    public let panelHeight: Int
    public let visible: Bool
}

public struct AudioStreamFormat: Sendable, Equatable {
    public let sampleRate: UInt32
    public let channels: UInt32
    public let bitsPerSample: UInt32

    public init(sampleRate: UInt32, channels: UInt32, bitsPerSample: UInt32) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
    }
}

public enum HostLinkPacket: Sendable {
    case framebuffer(FramebufferPacket)
    case panelPower(isOn: Bool, refreshHz: UInt32, brightnessSlider: UInt32)
    case cursorImage(HardwareCursorImage)
    case cursorPosition(HardwareCursorState)
    case colorMatrix([Float])
}

/// Binary packet encoders matching upstream `tiann/iDroid` `kernel/hostlink.h`.
public enum HostLinkEncoder {
    public static func touch(finger: UInt32, phase: UInt32, x: Float, y: Float) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_touch(&bytes, finger, phase, x, y)
        return Data(bytes)
    }

    public static func trackpad(finger: UInt32, phase: UInt32, x: Float, y: Float) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_trackpad(&bytes, finger, phase, x, y)
        return Data(bytes)
    }

    public static func pointer(buttons: UInt32, absolute: Bool, x: Float, y: Float) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_pointer(&bytes, buttons, absolute ? 1 : 0, x, y)
        return Data(bytes)
    }

    public static func mouseReport(slot: UInt32 = 0, buttons: UInt32, dx: Float, dy: Float, wheelH: Float = 0, wheelV: Float = 0) -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = drw_hostlink_encode_mouse_report(&bytes, slot, buttons, dx, dy, wheelH, wheelV)
        return Data(bytes)
    }

    public static func scroll(dy: Float, dx: Float = 0) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_scroll(&bytes, dy, dx)
        return Data(bytes)
    }

    public static func keyboardKey(slot: UInt32 = 0, hidPage: UInt32 = 0x07, hidUsage: UInt32, down: Bool) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_key(&bytes, slot, hidPage, hidUsage, down)
        return Data(bytes)
    }

    public static func hardwareButton(hidPage: UInt32, hidUsage: UInt32, down: Bool) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_button(&bytes, hidPage, hidUsage, down)
        return Data(bytes)
    }

    public static func optInCursor(_ enabled: Bool) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_optin(&bytes, DRW_MAGIC_IDCU, enabled ? 1 : 0)
        return Data(bytes)
    }

    public static func optInColorMatrix(_ enabled: Bool) -> Data {
        var bytes = [UInt8](repeating: 0, count: 20)
        _ = drw_hostlink_encode_optin(&bytes, DRW_MAGIC_IDCO, enabled ? 1 : 0)
        return Data(bytes)
    }
}

/// Stateful stream parser for HostLink panel TCP/Unix frames.
public final class HostLinkStreamDecoder: @unchecked Sendable {
    private var buffer = Data()

    public init() {}

    public func append(_ chunk: Data) -> [HostLinkPacket] {
        buffer.append(chunk)
        var packets: [HostLinkPacket] = []

        while buffer.count >= 16 {
            var hdr = drw_hostlink_header_t()
            let parsed = buffer.withUnsafeBytes { raw -> Bool in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                return drw_hostlink_parse_header(base, buffer.count, &hdr)
            }
            guard parsed else { break }

            switch hdr.magic {
            case DRW_MAGIC_IDFB:
                var meta = drw_frame_meta_t()
                guard drw_hostlink_decode_frame_meta(&hdr, &meta) else {
                    buffer.removeFirst(4)
                    continue
                }
                let needed = 16 + meta.payload_bytes
                guard buffer.count >= needed else { return packets }
                let pixels = buffer.subdata(in: 16..<needed)
                buffer.removeFirst(needed)
                packets.append(.framebuffer(FramebufferPacket(
                    width: Int(meta.width),
                    height: Int(meta.height),
                    sequence: meta.sequence,
                    rgbaPixels: pixels
                )))

            case DRW_MAGIC_IDCB:
                let w = Int(hdr.word1)
                let h = Int(hdr.word2)
                let payload = w * h * 4
                guard w > 0, h > 0, w <= 512, h <= 512 else {
                    buffer.removeFirst(16)
                    continue
                }
                let needed = 16 + payload
                guard buffer.count >= needed else { return packets }
                let pixels = buffer.subdata(in: 16..<needed)
                buffer.removeFirst(needed)
                packets.append(.cursorImage(HardwareCursorImage(
                    width: w,
                    height: h,
                    sequence: hdr.word3,
                    rgbaPixels: pixels
                )))

            case DRW_MAGIC_IDCP:
                var pos = drw_cursor_pos_t()
                if drw_hostlink_decode_cursor_pos(&hdr, &pos) {
                    packets.append(.cursorPosition(HardwareCursorState(
                        x: Int(pos.x),
                        y: Int(pos.y),
                        width: Int(pos.width),
                        height: Int(pos.height),
                        panelWidth: Int(pos.panel_width),
                        panelHeight: Int(pos.panel_height),
                        visible: pos.visible
                    )))
                }
                buffer.removeFirst(16)

            case DRW_MAGIC_IDPW:
                packets.append(.panelPower(isOn: hdr.word1 != 0, refreshHz: hdr.word2, brightnessSlider: hdr.word3))
                buffer.removeFirst(16)

            case DRW_MAGIC_IDCX:
                let needed = 16 + 36
                guard buffer.count >= needed else { return packets }
                let floatsData = buffer.subdata(in: 16..<needed)
                buffer.removeFirst(needed)
                var matrix: [Float] = []
                matrix.reserveCapacity(9)
                floatsData.withUnsafeBytes { raw in
                    let fptr = raw.bindMemory(to: UInt32.self)
                    for i in 0..<9 {
                        matrix.append(Float(bitPattern: UInt32(littleEndian: fptr[i])))
                    }
                }
                packets.append(.colorMatrix(matrix))

            default:
                // Fixed 16-byte control header (IDTS, IDSR, IDKL, IDGL, IDGC, IDGE, IDGV)
                buffer.removeFirst(16)
            }
        }
        return packets
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}

#if canImport(Network)
/// Asynchronous TCP client connecting to QEMU's forwarded HostLink panel/audio ports.
public final class HostLinkClient: @unchecked Sendable {
    private var panelConnection: NWConnection?
    private var audioConnection: NWConnection?
    private let queue = DispatchQueue(label: "space.dksocial.darwinarium.hostlink", qos: .userInteractive)
    private let decoder = HostLinkStreamDecoder()
    private var audioHeaderParsed = false
    private var audioScratch = Data()

    public var onPacket: (@Sendable (HostLinkPacket) -> Void)?
    public var onAudioFormat: (@Sendable (AudioStreamFormat) -> Void)?
    public var onAudioPCM: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (String) -> Void)?

    public init() {}

    public func connect(host: String = "127.0.0.1", panelPort: UInt16, audioPort: UInt16?) {
        disconnect()
        let nwHost = NWEndpoint.Host(host)

        if let pPort = NWEndpoint.Port(rawValue: panelPort) {
            let conn = NWConnection(host: nwHost, port: pPort, using: .tcp)
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.onStateChange?("HostLink panel connected on \(host):\(panelPort)")
                    self?.send(HostLinkEncoder.optInCursor(true))
                    self?.send(HostLinkEncoder.optInColorMatrix(true))
                    self?.receivePanelLoop()
                case .failed(let err):
                    self?.onStateChange?("HostLink panel failed: \(err.localizedDescription)")
                default:
                    break
                }
            }
            self.panelConnection = conn
            conn.start(queue: queue)
        }

        if let aPortNum = audioPort, let aPort = NWEndpoint.Port(rawValue: aPortNum) {
            let aConn = NWConnection(host: nwHost, port: aPort, using: .tcp)
            aConn.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    self?.onStateChange?("HostLink audio connected on \(host):\(aPortNum)")
                    self?.receiveAudioLoop()
                }
            }
            self.audioConnection = aConn
            aConn.start(queue: queue)
        }
    }

    public func send(_ data: Data) {
        queue.async { [weak self] in
            self?.panelConnection?.send(content: data, completion: .idempotent)
        }
    }

    public func disconnect() {
        queue.sync {
            panelConnection?.cancel()
            panelConnection = nil
            audioConnection?.cancel()
            audioConnection = nil
            decoder.reset()
            audioHeaderParsed = false
            audioScratch.removeAll(keepingCapacity: false)
        }
    }

    private func receivePanelLoop() {
        panelConnection?.receive(minimumIncompleteLength: 16, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                let packets = self.decoder.append(data)
                for pkt in packets {
                    self.onPacket?(pkt)
                }
            }
            if !isComplete && error == nil {
                self.receivePanelLoop()
            }
        }
    }

    private func receiveAudioLoop() {
        audioConnection?.receive(minimumIncompleteLength: 16, maximumLength: 32_768) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                if !self.audioHeaderParsed {
                    self.audioScratch.append(data)
                    if self.audioScratch.count >= 16 {
                        var fmt = drw_audio_format_t()
                        let ok = self.audioScratch.withUnsafeBytes { raw -> Bool in
                            guard let p = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
                            return drw_hostlink_decode_audio_header(p, self.audioScratch.count, &fmt)
                        }
                        if ok {
                            self.audioHeaderParsed = true
                            self.onAudioFormat?(AudioStreamFormat(
                                sampleRate: fmt.sample_rate,
                                channels: fmt.channels,
                                bitsPerSample: fmt.bits_per_sample
                            ))
                            let rem = self.audioScratch.dropFirst(16)
                            self.audioScratch.removeAll(keepingCapacity: false)
                            if !rem.isEmpty {
                                self.onAudioPCM?(Data(rem))
                            }
                        }
                    }
                } else {
                    self.onAudioPCM?(data)
                }
            }
            if !isComplete && error == nil {
                self.receiveAudioLoop()
            }
        }
    }
}
#endif
