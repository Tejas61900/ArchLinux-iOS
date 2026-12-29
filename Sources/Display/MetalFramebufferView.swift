// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import MetalKit

struct MetalFramebufferView: UIViewRepresentable {
    let zoomScale: CGFloat
    let panOffset: CGSize
    let onViewportResize: (CGSize) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.039, green: 0.047, blue: 0.075, alpha: 1.0)
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        let size = uiView.bounds.size
        if size.width > 0, size.height > 0, size != context.coordinator.lastSize {
            context.coordinator.lastSize = size
            let cb = onViewportResize
            Task { @MainActor in cb(size) }
        }
        uiView.setNeedsDisplay()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        var lastSize: CGSize = .zero
        private var commandQueue: MTLCommandQueue?

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let device = view.device else { return }
            if commandQueue == nil { commandQueue = device.makeCommandQueue() }
            guard let queue = commandQueue,
                  let descriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = queue.makeCommandBuffer(),
                  let encoder = cmd.makeRenderCommandEncoder(descriptor: descriptor) else {
                return
            }
            encoder.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
