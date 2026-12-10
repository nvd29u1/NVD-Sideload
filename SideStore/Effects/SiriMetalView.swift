// SiriMetalView.swift — iOS 27 Siri animation (Wave + Fluid Dots), rendered with Metal.
// Source: WillSuo-Github/Siri27SiriAnimation (MIT, Copyright (c) 2026 Will Suo)
// https://github.com/WillSuo-Github/Siri27SiriAnimation
// Copied into NVD Sideload 1.0 build 1 with two small adaptations:
//   1. SiriRenderer init is failable instead of fatalError — if Metal is
//      unavailable the view falls back to a static gradient, never a crash.
//   2. The animation pauses when Reduce Motion is on.
// The shaders (SiriShaders.metal, same folder) only draw; no network,
// permissions, or data access. iOS-only: on macOS this file compiles to nothing.

#if os(iOS)
import MetalKit
import SwiftUI

enum SiriAnimationMode: String, CaseIterable, Identifiable {
    case wave
    case fluidDots

    var id: Self { self }

    var title: String {
        switch self {
        case .wave:
            "Wave"
        case .fluidDots:
            "Fluid Dots"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .wave:
            "Siri wave animation"
        case .fluidDots:
            "Siri fluid dots animation"
        }
    }
}

/// Sóng Siri (Wave) chỉ dùng làm NỀN THAY THẾ cho thanh tiến độ cài
/// app đang chạy (tab Ứng dụng của tôi) — không có banner trang trí
/// nào dùng view này.
struct SiriMetalView: UIViewRepresentable {
    var mode: SiriAnimationMode

    func makeCoordinator() -> SiriRenderer? {
        SiriRenderer(mode: mode)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator?.device)
        view.delegate = context.coordinator
        view.colorPixelFormat = .bgra8Unorm
        // NVD Sideload 1.0 build 12: sóng trong suốt — dải sóng nổi
        // trên nền app chứ không nằm trong khung đen (clear alpha 0 +
        // không đục; shader trả alpha theo độ sáng sóng, pipeline có
        // blending — xem SiriShaders.metal waveMain).
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = UIAccessibility.isReduceMotionEnabled
        view.preferredFramesPerSecond = 60
        view.autoResizeDrawable = true
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator?.mode = mode
        uiView.isPaused = UIAccessibility.isReduceMotionEnabled
    }
}

private struct SiriShaderUniforms {
    var iResolution: SIMD2<Float>
    var iTime: Float
    var padding: Float = 0
}

final class SiriRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice

    var mode: SiriAnimationMode

    private let commandQueue: MTLCommandQueue
    private let wavePipeline: MTLRenderPipelineState
    private let fluidDotsPipeline: MTLRenderPipelineState
    private let startTime = CACurrentMediaTime()

    init?(mode: SiriAnimationMode) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeDefaultLibrary(bundle: .main),
              let wavePipeline = Self.makePipeline(
                device: device,
                library: library,
                fragmentName: "siriWaveFragment"
              ),
              let fluidDotsPipeline = Self.makePipeline(
                device: device,
                library: library,
                fragmentName: "siriFluidDotsFragment"
              )
        else {
            return nil
        }

        self.device = device
        self.mode = mode
        self.commandQueue = commandQueue
        self.wavePipeline = wavePipeline
        self.fluidDotsPipeline = fluidDotsPipeline

        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard
            let drawable = view.currentDrawable,
            let renderPassDescriptor = view.currentRenderPassDescriptor,
            let commandBuffer = commandQueue.makeCommandBuffer(),
            let commandEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
        else {
            return
        }

        var uniforms = SiriShaderUniforms(
            iResolution: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
            iTime: Float(CACurrentMediaTime() - startTime)
        )

        commandEncoder.setRenderPipelineState(pipeline(for: mode))
        commandEncoder.setFragmentBytes(
            &uniforms,
            length: MemoryLayout<SiriShaderUniforms>.stride,
            index: 0
        )
        commandEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        commandEncoder.endEncoding()

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func pipeline(for mode: SiriAnimationMode) -> MTLRenderPipelineState {
        switch mode {
        case .wave:
            wavePipeline
        case .fluidDots:
            fluidDotsPipeline
        }
    }

    private static func makePipeline(
        device: MTLDevice,
        library: MTLLibrary,
        fragmentName: String
    ) -> MTLRenderPipelineState? {
        guard
            let vertexFunction = library.makeFunction(name: "siriFullscreenVertex"),
            let fragmentFunction = library.makeFunction(name: fragmentName)
        else {
            return nil
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        // NVD Sideload 1.0 build 12: blending theo alpha để nền ngoài
        // sóng trong suốt (waveMain trả alpha theo độ sáng sóng).
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

        do {
            return try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            return nil
        }
    }
}

#endif
