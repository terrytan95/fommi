import SwiftUI
import MetalKit
import CoreImage
import VideoToolbox

// Decoder buffers are immutable once delivered. The display and thumbnail may retain them.
final class DisplayFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer?
    private let original: CGImage?
    init(_ pixels: CVPixelBuffer) { self.pixels = pixels; original = nil }
    init(_ image: CGImage) { original = image; pixels = nil }
    var width: Int { pixels.map(CVPixelBufferGetWidth) ?? original?.width ?? 0 }
    var height: Int { pixels.map(CVPixelBufferGetHeight) ?? original?.height ?? 0 }
    var image: CGImage? {
        guard let pixels else { return original }
        var cg: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &cg) == noErr else { return nil }
        return cg
    }
}

struct VideoSurface: View {
    let frame: DisplayFrame
    let cursor: CursorPosition?
    var body: some View {
        Group {
            if let pixels = frame.pixels, let renderer = VideoRenderer.shared {
                MetalPicture(renderer: renderer, pixels: pixels).allowsHitTesting(false)
            } else if let image = frame.image {
                Image(decorative: image, scale: 1).resizable()
            }
        }
        .overlay {
            if let cursor {
                GeometryReader { area in
                    Image(systemName: "cursorarrow").font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white).shadow(color: .black, radius: 1)
                        .offset(x: cursor.x * area.size.width, y: cursor.y * area.size.height)
                }.allowsHitTesting(false)
            }
        }
    }
}

@MainActor
private final class VideoRenderer {
    static let shared = VideoRenderer()
    let queue: MTLCommandQueue
    let context: CIContext
    private init?() {
        guard let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue() else { return nil }
        self.queue = queue
        context = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false])
    }
}

private final class VideoView: MTKView {
    var renderer: VideoRenderer?
    var pixels: CVPixelBuffer? {
        didSet { if pixels !== oldValue { setNeedsDisplay(bounds) } }
    }

    override func draw(_ rect: CGRect) {
        guard let renderer, let pixels, let target = currentDrawable,
              let command = renderer.queue.makeCommandBuffer() else { return }
        let source = CIImage(cvPixelBuffer: pixels)
        let scale = CGAffineTransform(scaleX: CGFloat(target.texture.width) / source.extent.width,
                                      y: CGFloat(target.texture.height) / source.extent.height)
        let fitted = source.transformed(by: scale)
        renderer.context.render(fitted, to: target.texture, commandBuffer: command,
                                bounds: fitted.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        command.present(target)
        command.commit()
    }
}

#if os(macOS)
private typealias VideoRepresentable = NSViewRepresentable
#else
private typealias VideoRepresentable = UIViewRepresentable
#endif

private struct MetalPicture: VideoRepresentable {
    let renderer: VideoRenderer
    let pixels: CVPixelBuffer

    private func make() -> VideoView {
        let view = VideoView(frame: .zero, device: renderer.queue.device)
        view.renderer = renderer
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.pixels = pixels
        return view
    }

    #if os(macOS)
    func makeNSView(context: Context) -> VideoView { make() }
    func updateNSView(_ view: VideoView, context: Context) { view.pixels = pixels }
    #else
    func makeUIView(context: Context) -> VideoView { make() }
    func updateUIView(_ view: VideoView, context: Context) { view.pixels = pixels }
    #endif
}
