import CoreMedia
import Foundation
import Synchronization
import VideoToolbox

struct EncodedFrame: Sendable {
    let bytes: Data
    var parameters: VideoParameters?
}

// Parameter sets travel outside the sample. A format change, including after
// JPEG, needs a fresh random-access picture before decoding dependent slices.
struct VideoParameters: Codable, Equatable, Sendable {
    let sequence: Data
    let picture: Data
    var vps: Data?

    var codec: Packet.Video { vps == nil ? .h264 : .hevc }

    var valid: Bool {
        guard (4...1024).contains(sequence.count), (2...1024).contains(picture.count) else { return false }
        if let vps {
            return (3...1024).contains(vps.count) && [vps, sequence, picture].enumerated().allSatisfy { index, bytes in
                bytes.count >= 3 && bytes.first == UInt8((32 + index) * 2) &&
                    bytes.dropFirst().first == 1
            }
        }
        return sequence.first.map { $0 & 0x9f == 7 } == true && picture.first.map { $0 & 0x9f == 8 } == true
    }

    func format() throws -> CMVideoFormatDescription {
        if let vps { return try CMVideoFormatDescription(hevcParameterSets: [vps, sequence, picture]) }
        return try CMVideoFormatDescription(h264ParameterSets: [sequence, picture])
    }

    static func validate(_ data: Data, codec: Packet.Video, requireKey: Bool) throws {
        guard codec != .jpeg, (5...Packet.maxImage).contains(data.count) else { throw Problem.incompatible }
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var offset = 0, count = 0
            var slice: UInt8?
            while offset < bytes.count {
                guard bytes.count - offset >= 5, count < 256 else { throw Problem.incompatible }
                let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian)
                offset += 4
                guard length > 0, length <= bytes.count - offset else { throw Problem.incompatible }
                // Reject in-band parameters so the dimension-checked format cannot be replaced.
                let type: UInt8
                let isSlice: Bool
                if codec == .hevc {
                    guard length >= 3, bytes[offset] & 0x81 == 0, (1...7).contains(bytes[offset + 1])
                    else { throw Problem.incompatible }
                    type = bytes[offset] >> 1
                    isSlice = type <= 9 || (16...21).contains(type)
                    guard isSlice || [35, 38, 39, 40].contains(type) else { throw Problem.incompatible }
                } else {
                    type = bytes[offset] & 0x9f
                    isSlice = type == 1 || type == 5
                    guard isSlice || [6, 9, 12].contains(type) else { throw Problem.incompatible }
                }
                if isSlice {
                    if let slice, slice != type { throw Problem.incompatible }
                    slice = type
                }
                count += 1
                offset += length
            }
            guard let slice, !requireKey || (codec == .hevc ? slice >= 16 : slice == 5)
            else { throw Problem.incompatible }
        }
    }
}

actor VideoDecoder {
    static var preferred: Packet.Video {
        guard VTIsHardwareDecodeSupported(kCMVideoCodecType_H264) else { return .jpeg }
        return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) ? .hevc : .h264
    }

    private var current: (VideoParameters, CMVideoFormatDescription, VTDecompressionSession)?

    func decode(_ data: Data, parameters: VideoParameters, resolution: Picture.Resolution) throws -> CGImage {
        guard parameters.valid else { throw Problem.incompatible }
        let changed = current?.0 != parameters
        try VideoParameters.validate(data, codec: parameters.codec, requireKey: changed)
        let format: CMVideoFormatDescription
        if let previous = current, !changed { format = previous.1 }
        else {
            guard let next = try? parameters.format()
            else { throw Problem.incompatible }
            format = next
        }
        let width = Int(format.dimensions.width), height = Int(format.dimensions.height)
        guard width > 0, width <= Int(resolution.box.width), height > 0, height <= Int(resolution.box.height)
        else { throw Problem.incompatible }
        if changed {
            var session: VTDecompressionSession?
            let pixels = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary
            let hardware = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true] as CFDictionary
            guard VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: hardware,
                    imageBufferAttributes: pixels, decompressionSessionOut: &session) == noErr, let session
            else { throw Problem.rendering }
            if let previous = current { VTDecompressionSessionInvalidate(previous.2) }
            current = (parameters, format, session)
        }
        guard let session = current?.2 else { throw Problem.rendering }
        let block = try CMBlockBuffer(length: data.count)
        try data.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let sample = try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1,
                                        sampleTimings: [], sampleSizes: [data.count])
        let result = Mutex<CGImage?>(nil)
        // No asynchronous or temporal processing. The callback completes before return.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [],
                                                       infoFlagsOut: nil) { status, flags, pixels, _, _ in
            guard status == noErr, !flags.contains(.frameDropped), let pixels,
                  CVPixelBufferGetWidth(pixels) == width, CVPixelBufferGetHeight(pixels) == height else { return }
            var image: CGImage?
            if VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image) == noErr {
                result.withLock { $0 = image }
            }
        }
        guard status == noErr, let image = result.withLock({ $0 }) else { throw Problem.rendering }
        guard image.width == width, image.height == height
        else { throw Problem.incompatible }
        return image
    }
}
