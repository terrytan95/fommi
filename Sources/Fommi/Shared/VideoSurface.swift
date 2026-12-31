import SwiftUI
import MetalKit
import CoreImage
import VideoToolbox

// Decoder buffers are immutable once delivered. The display and thumbnail may retain them.
final class DisplayFrame: @unchecked Sendable {
    let decodedAt = CACurrentMediaTime()
    @MainActor var onPresented: ((Double) -> Void)?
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
            if frame.pixels != nil, let renderer = VideoRenderer.shared {
                MetalPicture(renderer: renderer, picture: frame).allowsHitTesting(false)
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
    private var inFlight = 0
    private var pending = false
    var picture: DisplayFrame? {
        didSet {
            guard picture !== oldValue else { return }
            if window != nil && !bounds.isEmpty { draw() }
            else { setNeedsDisplay(bounds) }
        }
    }

    override func draw(_ rect: CGRect) {
        // Coalesce while the GPU is busy. Always submit the newest decoded picture.
        guard inFlight < 2 else { pending = true; return }
        pending = false
        guard let renderer, let picture, let pixels = picture.pixels, let target = currentDrawable,
              let command = renderer.queue.makeCommandBuffer() else { return }
        let source = CIImage(cvPixelBuffer: pixels)
        let scale = CGAffineTransform(scaleX: CGFloat(target.texture.width) / source.extent.width,
                                      y: CGFloat(target.texture.height) / source.extent.height)
        let fitted = source.transformed(by: scale)
        renderer.context.render(fitted, to: target.texture, commandBuffer: command,
                                bounds: fitted.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        #if !targetEnvironment(simulator)
        if picture.onPresented != nil {
            target.addPresentedHandler { drawable in
                let time = drawable.presentedTime
                Task { @MainActor in
                    guard time > picture.decodedAt else { return }
                    picture.onPresented?((time - picture.decodedAt) * 1000)
                    picture.onPresented = nil
                }
            }
        }
        #endif
        inFlight += 1
        command.addCompletedHandler { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                inFlight -= 1
                if pending { draw() }
            }
        }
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
    let picture: DisplayFrame

    private func make() -> VideoView {
        let view = VideoView(frame: .zero, device: renderer.queue.device)
        view.renderer = renderer
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.picture = picture
        return view
    }

    #if os(macOS)
    func makeNSView(context: Context) -> VideoView { make() }
    func updateNSView(_ view: VideoView, context: Context) { view.picture = picture }
    #else
    func makeUIView(context: Context) -> VideoView { make() }
    func updateUIView(_ view: VideoView, context: Context) { view.picture = picture }
    #endif
}
