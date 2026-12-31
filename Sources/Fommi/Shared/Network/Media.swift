import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension Picture.Resolution {
    var box: CGSize {
        switch self {
        case .auto: .zero
        case .r640x360: CGSize(width: 640, height: 360)
        case .r800x450: CGSize(width: 800, height: 450)
        case .r800x600: CGSize(width: 800, height: 600)
        case .r854x480: CGSize(width: 854, height: 480)
        case .r960x540: CGSize(width: 960, height: 540)
        case .r1024x576: CGSize(width: 1024, height: 576)
        case .r1024x768: CGSize(width: 1024, height: 768)
        case .r1152x648: CGSize(width: 1152, height: 648)
        case .hd: CGSize(width: 1280, height: 720)
        case .r1280x800: CGSize(width: 1280, height: 800)
        case .r1280x960: CGSize(width: 1280, height: 960)
        case .r1280x1024: CGSize(width: 1280, height: 1024)
        case .r1366x768: CGSize(width: 1366, height: 768)
        case .r1440x900: CGSize(width: 1440, height: 900)
        case .r1536x864: CGSize(width: 1536, height: 864)
        case .r1600x900: CGSize(width: 1600, height: 900)
        case .r1600x1200: CGSize(width: 1600, height: 1200)
        case .r1680x1050: CGSize(width: 1680, height: 1050)
        case .fullHD: CGSize(width: 1920, height: 1080)
        case .r1920x1200: CGSize(width: 1920, height: 1200)
        case .r2048x1152: CGSize(width: 2048, height: 1152)
        case .r2048x1536: CGSize(width: 2048, height: 1536)
        case .r2560x1080: CGSize(width: 2560, height: 1080)
        case .qhd: CGSize(width: 2560, height: 1440)
        case .r2560x1600: CGSize(width: 2560, height: 1600)
        case .r2880x1800: CGSize(width: 2880, height: 1800)
        case .r3200x1800: CGSize(width: 3200, height: 1800)
        case .r3440x1440: CGSize(width: 3440, height: 1440)
        case .r3840x2160: CGSize(width: 3840, height: 2160)
        }
    }

    func fitted(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let factor = min(box.width / size.width, box.height / size.height, 1)
        return CGSize(width: max(1, floor(size.width * factor)), height: max(1, floor(size.height * factor)))
    }
}

enum FrameCodec {
    @concurrent static func encode(_ image: CGImage) async throws -> Data {
        // Detailed 4K frames can exceed the wire budget even on a fast connection.
        for quality in [0.76, 0.46, 0.24] {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Problem.capture }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw Problem.capture }
            if (1...Packet.maxImage).contains(output.length) { return output as Data }
        }
        throw Problem.capture
    }

    @concurrent static func decode(_ data: Data, resolution: Picture.Resolution) async throws -> CGImage {
        // Check dimensions before allocating decompressed pixels.
        guard (1...Packet.maxImage).contains(data.count),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, width <= Int(resolution.box.width), height > 0, height <= Int(resolution.box.height),
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                  [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == width, image.height == height,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw Problem.incompatible }
        return image
    }
}

struct FrameMeter {
    private var start: ContinuousClock.Instant?
    private var count = 0
    private var last: ContinuousClock.Instant?
    private var interrupted = false
    private var strips = 0
    private(set) var continuous = false

    mutating func receive(at now: ContinuousClock.Instant, refinement: Bool = false) -> Double? {
        if let last, now - last > .milliseconds(200) { interrupted = true }
        last = now
        guard let start else { self.start = now; return nil }
        count += 1
        if refinement { strips += 1 }
        let elapsed = now - start
        guard elapsed >= .seconds(1) else { return nil }
        let interval = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        // Small desktop changes are source-paced, not evidence of a slow network.
        continuous = !interrupted && strips * 2 < count
        defer { self.start = now; count = 0; strips = 0; interrupted = false }
        return Double(count) / interval
    }
}
