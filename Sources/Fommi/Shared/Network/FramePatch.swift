import Compression
import CoreVideo
import Foundation

// The base is always the preceding accepted display frame, never the video
// decoder's reference surface. Strips are lossless BGRA and ordered over TLS.
struct FramePatch: Codable, Sendable {
    let width, height, row, rows: Int
    static let maximum = 2 * 1024 * 1024
    var valid: Bool {
        (1...3840).contains(width) && (1...2160).contains(height) &&
        (0..<height).contains(row) && (1...(height - row)).contains(rows) &&
        width * rows * 4 <= Self.maximum
    }

    @concurrent func applying(_ data: Data, to base: DisplayFrame) async throws -> DisplayFrame {
        guard valid, base.width == width, base.height == height, let previous = base.pixels,
              CVPixelBufferGetPixelFormatType(previous) == kCVPixelFormatType_32BGRA,
              (1...Self.maximum).contains(data.count) else { throw Problem.incompatible }
        let line = width * 4, length = rows * line
        var raw = [UInt8](repeating: 0, count: length + 1)
        let written = data.withUnsafeBytes { bytes in
            compression_decode_buffer(&raw, length + 1, bytes.baseAddress!.assumingMemoryBound(to: UInt8.self),
                                      data.count, nil, COMPRESSION_LZFSE)
        }
        guard written == length else { throw Problem.incompatible }
        guard CVPixelBufferLockBaseAddress(previous, .readOnly) == kCVReturnSuccess else { throw Problem.rendering }
        defer { CVPixelBufferUnlockBaseAddress(previous, .readOnly) }
        guard let src = CVPixelBufferGetBaseAddress(previous) else { throw Problem.rendering }
        let from = CVPixelBufferGetBytesPerRow(previous)

        // An idle refresh can repeat one already lossless row. Compare decoded bytes,
        // including the short final strip, before allocating a full replacement surface.
        let unchanged = raw.withUnsafeBytes { bytes in
            for i in 0..<rows {
                if memcmp(src + (row + i) * from, bytes.baseAddress! + i * line, line) != 0 { return false }
            }
            return true
        }
        if unchanged { return DisplayFrame(previous) }

        var result: CVPixelBuffer?
        let properties = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, properties, &result) == kCVReturnSuccess,
              let result, CVPixelBufferLockBaseAddress(result, []) == kCVReturnSuccess else { throw Problem.rendering }
        defer { CVPixelBufferUnlockBaseAddress(result, []) }
        CVBufferPropagateAttachments(previous, result)
        guard let dst = CVPixelBufferGetBaseAddress(result) else { throw Problem.rendering }
        let to = CVPixelBufferGetBytesPerRow(result)
        raw.withUnsafeBytes { bytes in
            for y in 0..<height {
                let target = dst + y * to
                if (row..<(row + rows)).contains(y) {
                    memcpy(target, bytes.baseAddress! + (y - row) * line, line)
                } else {
                    memcpy(target, src + y * from, line)
                }
            }
        }
        return DisplayFrame(result)
    }
}

#if os(macOS)
actor ScreenRefinement {
    private var previous: ScreenFrame?
    private var nextRow = 0
    private var refined = false

    // Compare consecutive captured buffers, not dirty rectangles from a stream
    // which may have dropped intermediate frames. A large change resumes video.
    func update(_ frame: ScreenFrame, enabled: Bool, idle: Bool) -> EncodedFrame? {
        let prior = previous
        previous = frame
        let keepDetail = refined
        refined = false
        guard enabled, let prior else { nextRow = 0; return nil }
        let old = prior.pixels, now = frame.pixels
        let width = CVPixelBufferGetWidth(now), height = CVPixelBufferGetHeight(now)
        guard (1...3840).contains(width), (1...2160).contains(height),
              width == CVPixelBufferGetWidth(old), height == CVPixelBufferGetHeight(old),
              CVPixelBufferGetPixelFormatType(now) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(old) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(old, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(old, .readOnly) }
        guard CVPixelBufferLockBaseAddress(now, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(now, .readOnly) }
        guard let a = CVPixelBufferGetBaseAddress(old), let b = CVPixelBufferGetBaseAddress(now) else { return nil }
        let stride = width * 4
        let sa = CVPixelBufferGetBytesPerRow(old), sb = CVPixelBufferGetBytesPerRow(now)
        var first = 0
        while first < height && memcmp(a + first * sa, b + first * sb, stride) == 0 { first += 1 }
        var rows: Int
        let unchanged = first == height
        if unchanged {
            // Re-encoding an identical complete sample would erase the lossless rows.
            guard idle || keepDetail else { nextRow = 0; return nil }
            first = idle && nextRow < height ? nextRow : 0
            rows = !idle || nextRow >= height ? 1 : min(height - first, FramePatch.maximum / stride)
        } else {
            var last = height - 1
            while last > first && memcmp(a + last * sa, b + last * sb, stride) == 0 { last -= 1 }
            rows = last - first + 1
            guard rows <= height / 6 else { nextRow = 0; return nil }
        }
        guard rows <= FramePatch.maximum / stride else { nextRow = 0; return nil }
        var pixels = [UInt8](repeating: 0, count: rows * stride)
        pixels.withUnsafeMutableBytes { bytes in
            for i in 0..<rows { memcpy(bytes.baseAddress! + i * stride, b + (first + i) * sb, stride) }
        }
        let capacity = idle ? 512 * 1024 : 32 * 1024
        var packed = [UInt8](repeating: 0, count: capacity)
        var length = compression_encode_buffer(&packed, capacity, pixels, pixels.count, nil, COMPRESSION_LZFSE)
        if length == 0 && unchanged && idle {
            // A noisy still can exceed the wire budget. Advance by a smaller complete
            // strip, never a partial dirty region of a changing picture.
            rows = min(rows, (capacity - 4096) / stride)
            length = compression_encode_buffer(&packed, capacity, pixels, rows * stride, nil, COMPRESSION_LZFSE)
        }
        guard length > 0 else { nextRow = 0; return nil }
        let patch = FramePatch(width: width, height: height, row: first, rows: rows)
        guard patch.valid else { nextRow = 0; return nil }
        refined = true
        if first == nextRow { nextRow += rows }
        return EncodedFrame(bytes: Data(packed.prefix(length)), patch: patch)
    }
}
#endif
