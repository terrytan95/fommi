import CoreMedia
import ScreenCaptureKit

// Keep audio independent of video reconfiguration and never register a microphone output.
final class SystemAudioFeed: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    let packets = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(3))

    static func configuration() -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.capturesAudio = true
        config.captureMicrophone = false
        config.excludesCurrentProcessAudio = true
        config.sampleRate = SystemAudioBuffer.rate
        config.channelCount = 1
        return config
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { packets.continuation.finish() }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.numSamples > 0 else { return }
        guard let bytes = Self.encode(sample) else { packets.continuation.finish(); return }
        let limit = SystemAudioBuffer.maxBytes
        if bytes.count <= limit {
            packets.continuation.yield(bytes)
        } else {
            for start in stride(from: 0, to: bytes.count, by: limit) {
                packets.continuation.yield(bytes.subdata(in: start..<min(start + limit, bytes.count)))
            }
        }
    }

    static func encode(_ sample: CMSampleBuffer) -> Data? {
        guard sample.isValid, sample.dataReadiness == .ready,
              let format = sample.formatDescription?.audioStreamBasicDescription,
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mSampleRate == Double(SystemAudioBuffer.rate), format.mChannelsPerFrame == 1,
              format.mBitsPerChannel == 32, format.mBytesPerFrame == 4,
              (1...SystemAudioBuffer.rate / 10).contains(sample.numSamples) else { return nil }
        return try? sample.withAudioBufferList { buffers, _ in
            guard buffers.count == 1, buffers[0].mDataByteSize == sample.numSamples * 4,
                  let data = buffers[0].mData else { return nil }
            let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: sample.numSamples)
            let pcm = samples.map { value in
                value.isFinite ? Int16(max(-1, min(1, value)) * 32767).littleEndian : 0
            }
            return pcm.withUnsafeBytes { Data($0) }
        }
    }
}
