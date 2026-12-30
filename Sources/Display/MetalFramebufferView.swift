// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import MetalKit

/// Thread-safe GPU texture store updated directly from RFBClient dirty rectangles (zero full-frame CGImage copies).
final class MetalFramebufferStore: @unchecked Sendable {
    private let lock = NSLock()
    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private var texture: MTLTexture?
    private(set) var width: Int = 0
    private(set) var height: Int = 0
    private(set) var hasFrame: Bool = false
    weak var mtkView: MTKView?

    func reset() {
        lock.lock()
        texture = nil
        width = 0
        height = 0
        hasFrame = false
        lock.unlock()
    }

    func resize(width: Int, height: Int) {
        guard width > 0, height > 0, let device else { return }
        lock.lock()
        if self.width != width || self.height != height || texture == nil {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            texture = device.makeTexture(descriptor: desc)
            self.width = width
            self.height = height
        }
        lock.unlock()
    }

    func uploadRect(pixels: Data, x: Int, y: Int, w: Int, h: Int, fbWidth: Int, fbHeight: Int) {
        guard w > 0, h > 0, x >= 0, y >= 0, x + w <= fbWidth, y + h <= fbHeight else { return }
        lock.lock()
        if width != fbWidth || height != fbHeight || texture == nil {
            if let device {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm,
                    width: fbWidth,
                    height: fbHeight,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                desc.storageMode = .shared
                texture = device.makeTexture(descriptor: desc)
                width = fbWidth
                height = fbHeight
            }
        }
        if let tex = texture {
            pixels.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                let region = MTLRegionMake2D(x, y, w, h)
                tex.replace(region: region, mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
            }
            hasFrame = true
        }
        lock.unlock()
    }

    func snapshotTexture() -> (MTLTexture?, Int, Int) {
        lock.lock()
        let result = (texture, width, height)
        lock.unlock()
        return result
    }

    func requestDraw() {
        DispatchQueue.main.async { [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }
}

struct MetalFramebufferView: UIViewRepresentable {
    let store: MetalFramebufferStore
    let targetFPS: Int
    let onViewportResize: (CGSize) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = store.device ?? MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.039, green: 0.047, blue: 0.075, alpha: 1.0)
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.preferredFramesPerSecond = max(15, targetFPS)
        view.framebufferOnly = true
        view.delegate = context.coordinator
        store.mtkView = view
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        uiView.preferredFramesPerSecond = max(15, targetFPS)
        let size = uiView.bounds.size
        if size.width > 0, size.height > 0, size != context.coordinator.lastSize {
            context.coordinator.lastSize = size
            let cb = onViewportResize
            Task { @MainActor in cb(size) }
        }
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let store: MetalFramebufferStore
        var lastSize: CGSize = .zero
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private var samplerState: MTLSamplerState?

        init(store: MetalFramebufferStore) {
            self.store = store
            super.init()
            if let device = store.device {
                buildPipeline(device: device)
            }
        }

        private func buildPipeline(device: MTLDevice) {
            let shaderSource = """
            #include <metal_stdlib>
            using namespace metal;

            struct VertexOut {
                float4 position [[position]];
                float2 texCoord;
            };

            struct QuadUniforms {
                float2 scale;
            };

            vertex VertexOut archos_quad_vertex(uint vid [[vertex_id]],
                                                constant QuadUniforms &u [[buffer(0)]]) {
                const float2 pos[4] = {
                    float2(-1.0,  1.0),
                    float2( 1.0,  1.0),
                    float2(-1.0, -1.0),
                    float2( 1.0, -1.0)
                };
                const float2 uv[4] = {
                    float2(0.0, 0.0),
                    float2(1.0, 0.0),
                    float2(0.0, 1.0),
                    float2(1.0, 1.0)
                };
                VertexOut out;
                out.position = float4(pos[vid] * u.scale, 0.0, 1.0);
                out.texCoord = uv[vid];
                return out;
            }

            fragment float4 archos_quad_fragment(VertexOut in [[stage_in]],
                                                 texture2d<float> tex [[texture(0)]],
                                                 sampler samp [[sampler(0)]]) {
                float4 c = tex.sample(samp, in.texCoord);
                return float4(c.rgb, 1.0);
            }
            """

            guard let library = try? device.makeLibrary(source: shaderSource, options: nil),
                  let vert = library.makeFunction(name: "archos_quad_vertex"),
                  let frag = library.makeFunction(name: "archos_quad_fragment") else {
                return
            }

            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vert
            desc.fragmentFunction = frag
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineState = try? device.makeRenderPipelineState(descriptor: desc)

            let sampDesc = MTLSamplerDescriptor()
            sampDesc.minFilter = .linear
            sampDesc.magFilter = .linear
            sampDesc.sAddressMode = .clampToEdge
            sampDesc.tAddressMode = .clampToEdge
            samplerState = device.makeSamplerState(descriptor: sampDesc)
            commandQueue = device.makeCommandQueue()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let device = view.device else { return }
            if pipelineState == nil {
                buildPipeline(device: device)
            }
            guard let queue = commandQueue,
                  let descriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = queue.makeCommandBuffer(),
                  let encoder = cmd.makeRenderCommandEncoder(descriptor: descriptor) else {
                return
            }

            let (tex, fbW, fbH) = store.snapshotTexture()
            if let tex, let pipeline = pipelineState, let sampler = samplerState,
               fbW > 0, fbH > 0, view.drawableSize.width > 0, view.drawableSize.height > 0 {
                let fbAspect = Float(fbW) / Float(fbH)
                let viewAspect = Float(view.drawableSize.width) / Float(view.drawableSize.height)
                var scale = SIMD2<Float>(1.0, 1.0)
                if viewAspect > fbAspect {
                    scale.x = fbAspect / viewAspect
                } else {
                    scale.y = viewAspect / fbAspect
                }
                encoder.setRenderPipelineState(pipeline)
                encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
                encoder.setFragmentTexture(tex, index: 0)
                encoder.setFragmentSamplerState(sampler, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }

            encoder.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
