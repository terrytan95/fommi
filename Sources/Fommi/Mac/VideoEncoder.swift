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
    private var index: Int64 = 0
    private nonisolated let ready = Mutex(false)
    private let rate: Picture.Rate

    init(rate: Picture.Rate) { self.rate = rate }

    func prepare(width: Int, height: Int, preferred: Packet.Video) {
        codec = preferred
        index = 0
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

    func encode(_ frame: ScreenFrame) -> EncodedFrame? {
        guard let session, !Task.isCancelled else { return nil }
        let hevc = codec == .hevc
        let output = Mutex<EncodedFrame?>(nil)
        let time = CMTime(value: index, timescale: Int32(rate.rawValue))
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: frame.pixels,
            presentationTimeStamp: time, duration: .invalid, frameProperties: nil, infoFlagsOut: nil) {
                status, flags, sample in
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
            output.withLock { $0 = EncodedFrame(bytes: bytes, parameters: params) }
        }
        guard status == noErr, VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: time) == noErr,
              let encoded = output.withLock({ $0 }),
              (try? VideoParameters.validate(encoded.bytes, codec: codec, requireKey: index == 0)) != nil else {
            VTCompressionSessionInvalidate(session)
            self.session = nil
            if let lower = codec.fallback, !Task.isCancelled {
                prepare(width: CVPixelBufferGetWidth(frame.pixels), height: CVPixelBufferGetHeight(frame.pixels),
                        preferred: lower)
                return encode(frame)
            }
            return nil
        }
        index += 1
        return encoded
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
        let bitrate = min(35_000_000, max(2_000_000, width * height * min(90, max(30, rate)) / 10))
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
