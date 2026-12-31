import Foundation
import Synchronization
import VideoToolbox

// A capture owns its encoder. Resolution changes and new approvals start a new GOP.
actor VideoEncoder {
    private static let hardware: Set<CMVideoCodecType> = {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let entries = list as? [[CFString: Any]] else { return [] }
        return Set(entries.compactMap { entry -> CMVideoCodecType? in
            guard entry[kVTVideoEncoderList_IsHardwareAccelerated] as? Bool == true else { return nil }
            return entry[kVTVideoEncoderList_CodecType] as? CMVideoCodecType
        })
    }()

    static func preferred(for limit: Packet.Video) -> Packet.Video {
        if limit == .hevc && hardware.contains(kCMVideoCodecType_HEVC) { return .hevc }
        if limit != .jpeg && hardware.contains(kCMVideoCodecType_H264) { return .h264 }
        return .jpeg
    }

    private var codec = Packet.Video.jpeg
    private var session: VTCompressionSession?
    private var lastPercent = 100
    private var index: Int64 = 0
    private nonisolated let ready = Mutex(false)
    private let rate: Picture.Rate

    init(rate: Picture.Rate) { self.rate = rate }

    func prepare(width: Int, height: Int, preferred: Packet.Video) {
        if let session { VTCompressionSessionInvalidate(session); self.session = nil }
        codec = preferred
        index = 0
        lastPercent = 100
        while let lower = codec.fallback {
            session = makeSession(width: width, height: height, rate: rate.rawValue)
            if session != nil { break }
            codec = lower
        }
        ready.withLock { $0 = session != nil }
    }

    // Hardware initialization can take hundreds of milliseconds after a cold start.
    // Use JPEG during that time so neither the first frame nor input has to wait.
    nonisolated var available: Bool { ready.withLock { $0 } }

    func encode(_ frame: ScreenFrame, percent: Int = 100, forceKey: Bool = false) async -> EncodedFrame? {
        guard let session, !Task.isCancelled else { return nil }
        let hevc = codec == .hevc
        if percent != lastPercent {
            let base = bitrate(width: CVPixelBufferGetWidth(frame.pixels), height: CVPixelBufferGetHeight(frame.pixels),
                               rate: rate.rawValue)
            let target = max(750_000, min(35_000_000, base * min(150, max(35, percent)) / 100))
            if VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate,
                                    value: target as CFNumber) == noErr { lastPercent = percent }
        }
        let (results, output) = AsyncStream<EncodedFrame>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let time = CMTime(value: index, timescale: Int32(rate.rawValue))
        let options = forceKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: frame.pixels,
            presentationTimeStamp: time, duration: .invalid, frameProperties: options, infoFlagsOut: nil) {
                status, flags, sample in
            defer { output.finish() }
            guard status == noErr, !flags.contains(.frameDropped), let sample, sample.isValid,
                  let format = sample.formatDescription, format.nalUnitHeaderLength == 4,
                  format.parameterSets.count == (hevc ? 3 : 2), let block = sample.dataBuffer,
                  (1...Packet.maxImage).contains(block.dataLength) else { return }
            let sets = format.parameterSets
            let params = VideoParameters(sequence: sets[hevc ? 1 : 0], picture: sets[hevc ? 2 : 1],
                                         vps: hevc ? sets[0] : nil)
            var bytes = Data(count: block.dataLength)
            do { try bytes.withUnsafeMutableBytes { try block.copyDataBytes(to: $0) } }
            catch { return }
            guard params.valid else { return }
            output.yield(EncodedFrame(bytes: bytes, parameters: params))
        }
        if status != noErr { output.finish() }
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            output.finish()
        }
        var iterator = results.makeAsyncIterator()
        let next = await iterator.next()
        timeout.cancel()
        guard self.session === session else { return nil }
        guard status == noErr, let encoded = next,
              (try? VideoParameters.validate(encoded.bytes, codec: codec, requireKey: forceKey || index == 0)) != nil else {
            VTCompressionSessionInvalidate(session)
            self.session = nil
            // If the encoder ignored the sync request, retry once with a fresh session.
            if forceKey, !Task.isCancelled {
                prepare(width: CVPixelBufferGetWidth(frame.pixels), height: CVPixelBufferGetHeight(frame.pixels),
                        preferred: codec)
                return await encode(frame, percent: percent)
            }
            if let lower = codec.fallback, !Task.isCancelled {
                prepare(width: CVPixelBufferGetWidth(frame.pixels), height: CVPixelBufferGetHeight(frame.pixels),
                        preferred: lower)
                return await encode(frame, percent: percent)
            }
            return nil
        }
        index += 1
        return encoded
    }

    private func bitrate(width: Int, height: Int, rate: Int) -> Int {
        min(35_000_000, max(2_000_000, width * height * min(90, max(30, rate)) / 10))
    }

    private func makeSession(width: Int, height: Int, rate: Int) -> VTCompressionSession? {
        guard width.isMultiple(of: 2), height.isMultiple(of: 2), rate > 0 else { return nil }
        let specification = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
                             kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
        var encoder: VTCompressionSession?
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
            codecType: codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
            encoderSpecification: specification,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil,
            refcon: nil, compressionSessionOut: &encoder) == noErr, let encoder else { return nil }
        let bitrate = bitrate(width: width, height: height, rate: rate)
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ExpectedFrameRate: rate,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: rate * 2,
            kVTCompressionPropertyKey_AverageBitRate: bitrate
        ]
        guard VTSessionSetProperties(encoder, propertyDictionary: properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(encoder) == noErr else {
            VTCompressionSessionInvalidate(encoder)
            return nil
        }
        return encoder
    }
}
