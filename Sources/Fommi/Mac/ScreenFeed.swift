import CoreMedia
import ScreenCaptureKit
import Synchronization
import VideoToolbox

// ScreenCaptureKit owns these buffers. Retain one read-only reference until encoding finishes.
struct ScreenFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer
    let received: ContinuousClock.Instant

    func encode(using encoder: VideoEncoder?, percent: Int = 100, forceKey: Bool = false) async throws -> EncodedFrame {
        if let encoder, encoder.available, let output = await encoder.encode(self, percent: percent, forceKey: forceKey) { return output }
        try Task.checkCancellation()
        return try await EncodedFrame(bytes: jpeg())
    }

    @concurrent func jpeg() async throws -> Data {
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr, let image
        else { throw Problem.capture }
        return try await FrameCodec.encode(image)
    }
}

final class ScreenFeed: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private let frames = AsyncStream<ScreenFrame?>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let stopped = Mutex(false)
    var active: Bool { !stopped.withLock { $0 } }

    func close() {
        stopped.withLock { $0 = true }
        frames.continuation.finish()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { close() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                  as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { close(); return }
        receive(status, pixels: sample.imageBuffer)
    }

    func receive(_ status: SCFrameStatus, pixels: CVPixelBuffer?) {
        switch status {
        case .complete, .started:
            if let pixels { frames.continuation.yield(ScreenFrame(pixels: pixels, received: .now)) }
        case .idle: break
        default: close()
        }
    }

    // One consumer. An idle display can stop producing frames. Request a fresh still
    // instead of extending the media lease with an old frame or a network heartbeat.
    func next() async throws -> ScreenFrame? {
        let wake = Task { [continuation = frames.continuation] in
            try await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { continuation.yield(nil) }
        }
        defer { wake.cancel() }
        var iterator = frames.stream.makeAsyncIterator()
        guard let result = await iterator.next(), active, !Task.isCancelled else { throw Problem.capture }
        guard let result, ContinuousClock.now - result.received < .milliseconds(250) else { return nil }
        return result
    }
}
