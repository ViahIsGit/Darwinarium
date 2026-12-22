// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MetalKit
import DarwinariumCore
#if canImport(UIKit)
import UIKit
#endif

/// Uniform buffer layout matching `DisplayUniforms` in `FramebufferPresenter.metal`.
private struct DisplayUniforms {
    var col0: SIMD3<Float> = SIMD3(1, 0, 0)
    var pad0: Float = 0
    var col1: SIMD3<Float> = SIMD3(0, 1, 0)
    var pad1: Float = 0
    var col2: SIMD3<Float> = SIMD3(0, 0, 1)
    var pad2: Float = 0
    var useColorMatrix: UInt32 = 0
    var cursorVisible: UInt32 = 0
    var cursorRectNormalized: SIMD4<Float> = .zero
}

/// Manages double-buffered `MTLTexture` uploads from HostLink `IDFB` frames and presents
/// them onto an `MTKView` via Metal without intermediate UIImage/CGImage conversions.
public final class MetalFramebufferRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private let lock = NSLock()

    // Double-buffered shared-memory textures to minimize CPU->GPU copies
    private var frameTextures: [MTLTexture?] = [nil, nil]
    private var activeTextureIndex: Int = 0
    private var cursorTexture: MTLTexture?
    private var uniforms = DisplayUniforms()
    private var latestFrameSize: CGSize = .zero
    private var latestPixels: Data?

    public override init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        super.init()
        buildPipeline()
    }

    private func buildPipeline() {
        guard let device,
              let library = device.makeDefaultLibrary(),
              let vert = library.makeFunction(name: "darwinarium_fullscreen_vertex"),
              let frag = library.makeFunction(name: "darwinarium_present_fragment") else {
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vert
        desc.fragmentFunction = frag
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        self.pipelineState = try? device.makeRenderPipelineState(descriptor: desc)

        // 1x1 transparent fallback cursor texture
        let cdesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        cdesc.storageMode = .shared
        cdesc.usage = [.shaderRead]
        if let tex = device.makeTexture(descriptor: cdesc) {
            var zero: UInt32 = 0
            tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
            self.cursorTexture = tex
        }
    }

    public func uploadFramebuffer(_ packet: FramebufferPacket) {
        guard let device, packet.width > 0, packet.height > 0 else { return }
        let nextIndex = (activeTextureIndex + 1) % 2

        lock.lock()
        var tex = frameTextures[nextIndex]
        if tex == nil || tex?.width != packet.width || tex?.height != packet.height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm,
                width: packet.width,
                height: packet.height,
                mipmapped: false
            )
            desc.storageMode = .shared
            desc.usage = [.shaderRead]
            tex = device.makeTexture(descriptor: desc)
            frameTextures[nextIndex] = tex
        }
        lock.unlock()

        guard let targetTex = tex else { return }
        let bytesPerRow = packet.width * 4
        packet.rgbaPixels.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            targetTex.replace(
                region: MTLRegionMake2D(0, 0, packet.width, packet.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: bytesPerRow
            )
        }

        lock.lock()
        activeTextureIndex = nextIndex
        latestFrameSize = CGSize(width: packet.width, height: packet.height)
        latestPixels = packet.rgbaPixels
        lock.unlock()
    }

    public func uploadCursorImage(_ img: HardwareCursorImage) {
        guard let device, img.width > 0, img.height > 0 else { return }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: img.width,
            height: img.height,
            mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        img.rgbaPixels.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, img.width, img.height),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: img.width * 4
            )
        }
        lock.lock()
        cursorTexture = tex
        lock.unlock()
    }

    public func updateCursorPosition(_ state: HardwareCursorState) {
        lock.lock()
        defer { lock.unlock() }
        uniforms.cursorVisible = state.visible ? 1 : 0
        let pw = max(Float(state.panelWidth), 1)
        let ph = max(Float(state.panelHeight), 1)
        uniforms.cursorRectNormalized = SIMD4<Float>(
            Float(state.x) / pw,
            Float(state.y) / ph,
            Float(state.width) / pw,
            Float(state.height) / ph
        )
    }

    public func updateColorMatrix(_ m: [Float]) {
        guard m.count == 9 else { return }
        lock.lock()
        defer { lock.unlock() }
        // Row-major 3x3 matrix from HostLink 'IDCX' converted to column-major Metal float3x3
        uniforms.col0 = SIMD3(m[0], m[3], m[6])
        uniforms.col1 = SIMD3(m[1], m[4], m[7])
        uniforms.col2 = SIMD3(m[2], m[5], m[8])
        uniforms.useColorMatrix = 1
    }

    /// Captures the latest real guest RGBA framebuffer as PNG data (returns nil if no real frame arrived yet).
    public func capturePNGScreenshot() -> Data? {
        lock.lock()
        let pixels = latestPixels
        let size = latestFrameSize
        lock.unlock()

        guard let pixels, size.width > 0, size.height > 0 else { return nil }
        let width = Int(size.width)
        let height = Int(size.height)
        guard pixels.count >= width * height * 4 else { return nil }

        #if canImport(UIKit)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cgImage).pngData()
        #else
        return nil
        #endif
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    public func draw(in view: MTKView) {
        lock.lock()
        let fbTex = frameTextures[activeTextureIndex]
        let curTex = cursorTexture
        var localUniforms = uniforms
        lock.unlock()

        guard let commandQueue,
              let pipelineState,
              let drawable = view.currentDrawable,
              let renderPass = view.currentRenderPassDescriptor,
              let fbTex,
              let curTex,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let encoder = cmdBuf.makeRenderCommandEncoder(descriptor: renderPass) else {
            return
        }

        encoder.setRenderPipelineState(pipelineState)
        encoder.setFragmentTexture(fbTex, index: 0)
        encoder.setFragmentTexture(curTex, index: 1)
        encoder.setFragmentBytes(&localUniforms, length: MemoryLayout<DisplayUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()

        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}

#if canImport(UIKit)
/// SwiftUI wrapper around MTKView for presenting guest OS framebuffers.
struct MetalFramebufferView: UIViewRepresentable {
    let renderer: MetalFramebufferRenderer
    let preferredFPS: Int

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.delegate = renderer
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = max(15, min(60, preferredFPS))
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        uiView.preferredFramesPerSecond = max(15, min(60, preferredFPS))
    }
}
#endif
