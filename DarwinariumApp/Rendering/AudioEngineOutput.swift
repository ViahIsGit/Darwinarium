// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import AVFoundation
import DarwinariumCore
import CDarwinariumBridge

/// Plays real guest PCM audio received from iDroid HostLink (`IDAU`, TCP 27043)
/// through iOS `AVAudioEngine` using CDarwinariumBridge's lock-safe PCM ring buffer.
public final class AudioEngineOutput: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let ring: OpaquePointer?
    private var currentFormat = AudioStreamFormat(sampleRate: 48_000, channels: 2, bitsPerSample: 32)
    private var isRunning = false

    public init(bufferCapacityBytes: Int = 262_144) {
        self.ring = drw_pcm_ring_create(bufferCapacityBytes)
    }

    deinit {
        stop()
        if let ring {
            drw_pcm_ring_destroy(ring)
        }
    }

    public func configure(format: AudioStreamFormat) {
        currentFormat = format
        if isRunning {
            stop()
            start()
        }
    }

    public func enqueuePCM(_ data: Data) {
        guard let ring, !data.isEmpty else { return }
        data.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            _ = drw_pcm_ring_write(ring, ptr, data.count)
        }
    }

    public func start() {
        guard !isRunning, let ring else { return }
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)
        #endif

        let sampleRate = Double(currentFormat.sampleRate)
        let channels = AVAudioChannelCount(max(1, min(2, currentFormat.channels)))
        let bitsPerSample = currentFormat.bitsPerSample

        guard let outFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        ) else { return }

        let node = AVAudioSourceNode(format: outFormat) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            let chCount = Int(channels)

            if bitsPerSample == 32 {
                let bytesNeeded = frames * chCount * 4
                var scratch = [UInt8](repeating: 0, count: bytesNeeded)
                let got = drw_pcm_ring_read(ring, &scratch, bytesNeeded)
                scratch.withUnsafeBytes { raw in
                    let fptr = raw.bindMemory(to: Float.self)
                    let validFrames = got / (chCount * 4)
                    for ch in 0..<min(chCount, abl.count) {
                        guard let dst = abl[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                        for i in 0..<frames {
                            dst[i] = i < validFrames ? fptr[i * chCount + ch] : 0
                        }
                    }
                }
            } else {
                // Signed 16-bit interleaved PCM (iPad / macOS guest)
                let bytesNeeded = frames * chCount * 2
                var scratch = [UInt8](repeating: 0, count: bytesNeeded)
                let got = drw_pcm_ring_read(ring, &scratch, bytesNeeded)
                scratch.withUnsafeBytes { raw in
                    let iptr = raw.bindMemory(to: Int16.self)
                    let validFrames = got / (chCount * 2)
                    for ch in 0..<min(chCount, abl.count) {
                        guard let dst = abl[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                        for i in 0..<frames {
                            dst[i] = i < validFrames ? Float(iptr[i * chCount + ch]) / 32768.0 : 0
                        }
                    }
                }
            }
            return noErr
        }

        self.sourceNode = node
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: outFormat)
        do {
            try engine.start()
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    public func stop() {
        guard isRunning else { return }
        engine.stop()
        if let node = sourceNode {
            engine.detach(node)
            sourceNode = nil
        }
        if let ring {
            drw_pcm_ring_reset(ring)
        }
        isRunning = false
    }
}
