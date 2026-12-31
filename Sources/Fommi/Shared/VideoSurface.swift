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
    fileprivate var source: CIImage? {
        if let pixels { return CIImage(cvPixelBuffer: pixels) }
        return original.map { CIImage(cgImage: $0) }
    }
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
            if let renderer = VideoRenderer.shared {
                MetalPicture(renderer: renderer, picture: frame).allowsHitTesting(false)
            } else if let image = frame.image {
                Image(decorative: image, scale: 1).resizable()
            }
        }
        .overlay {
            if let cursor {
                RemoteArrow(point: CGPoint(x: cursor.x, y: cursor.y))
            }
        }
    }
}

struct RemoteArrow: View {
    let point: CGPoint

    var body: some View {
        GeometryReader { area in
            let arrow = Path { path in
                path.addLines([.zero, CGPoint(x: 0, y: 17), CGPoint(x: 4.4, y: 13),
                               CGPoint(x: 7.8, y: 20), CGPoint(x: 11, y: 18.5),
                               CGPoint(x: 7.7, y: 11.5), CGPoint(x: 14, y: 11.5)])
                path.closeSubpath()
            }
            arrow.fill(.black)
                .overlay(arrow.stroke(.white, style: StrokeStyle(lineWidth: 1.25, lineJoin: .round)))
                .frame(width: 14, height: 20)
                .offset(x: point.x * area.size.width, y: point.y * area.size.height)
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

@MainActor
private final class VideoRenderer {
    static let shared = VideoRenderer()
    let queue: MTLCommandQueue
    let context: CIContext
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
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
            // Let MetalKit coalesce arrivals on the display cycle, including resizes.
            setNeedsDisplay(bounds)
        }
    }

    override func draw(_ rect: CGRect) {
        // Coalesce while the GPU is busy. Always submit the newest decoded picture.
        guard inFlight < 2 else { pending = true; return }
        pending = false
        guard let renderer, let picture, let source = picture.source, let target = currentDrawable,
              let command = renderer.queue.makeCommandBuffer() else { return }
        let bounds = CGRect(x: 0, y: 0, width: target.texture.width, height: target.texture.height)
        let scale = CGAffineTransform(scaleX: bounds.width / source.extent.width,
                                      y: bounds.height / source.extent.height)
        let fitted = source.clampedToExtent().transformed(by: scale).cropped(to: bounds)
            .settingAlphaOne(in: bounds)
        renderer.context.render(fitted, to: target.texture, commandBuffer: command,
                                bounds: bounds, colorSpace: renderer.colorSpace)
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
                if pending { setNeedsDisplay(self.bounds) }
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
        #if os(macOS)
        view.colorspace = renderer.colorSpace
        #else
        (view.layer as? CAMetalLayer)?.colorspace = renderer.colorSpace
        #endif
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
