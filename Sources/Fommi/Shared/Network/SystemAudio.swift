import AVFAudio
import Foundation
import os

// Mono, signed 16-bit little-endian PCM. Keep at most 100 ms and prime 20 ms after starvation.
struct SystemAudioBuffer {
    static let rate = 48_000
    static let maxBytes = rate * 2 / 25
    private var samples = [Float](repeating: 0, count: rate / 10)
    private var head = 0
    private(set) var count = 0
    private var primed = false

    mutating func append(_ data: Data) {
        data.withUnsafeBytes { bytes in
            for offset in stride(from: 0, to: bytes.count - 1, by: 2) {
                let value = bytes.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                samples[(head + count) % samples.count] = Float(Int16(littleEndian: value)) / 32768
                if count == samples.count { head = (head + 1) % samples.count }
                else { count += 1 }
            }
        }
        if count >= Self.rate / 50 { primed = true }
    }

    mutating func render(_ output: UnsafeMutableBufferPointer<Float>) {
        guard primed else { return }
        let length = min(count, output.count)
        for i in 0..<length { output[i] = samples[(head + i) % samples.count] }
        head = (head + length) % samples.count
        count -= length
        if length < output.count { primed = false }
    }
}

@MainActor
final class SystemAudioPlayer {
    private var engine: AVAudioEngine?
    private let makeEngine: () throws -> AVAudioEngine
    private let buffer = OSAllocatedUnfairLock(initialState: SystemAudioBuffer())

    init(makeEngine: @escaping () throws -> AVAudioEngine = { AVAudioEngine() }) {
        self.makeEngine = makeEngine
    }

    func play(_ bytes: Data) throws {
        if engine == nil {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(SystemAudioBuffer.rate), channels: 1)
            else { throw Problem.rendering }
            let engine = try makeEngine()
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try session.setActive(true)
            #endif
            self.engine = engine
            let source = AVAudioSourceNode(format: format) { @Sendable [buffer] _, _, frames, list in
                guard list.pointee.mNumberBuffers == 1,
                      Int(list.pointee.mBuffers.mDataByteSize) >= Int(frames) * MemoryLayout<Float>.stride,
                      let data = list.pointee.mBuffers.mData else { return kAudio_ParamError }
                let output = UnsafeMutableBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: Int(frames))
                output.initialize(repeating: 0)
                // The render thread never waits on a network write.
                buffer.withLockIfAvailableUnchecked { $0.render(output) }
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            do { try engine.start() } catch { stop(); throw error }
        }
        guard engine?.isRunning == true else { throw Problem.rendering }
        buffer.withLock { $0.append(bytes) }
    }

    func stop() {
        guard let engine else { return }
        engine.stop()
        self.engine = nil
        buffer.withLock { $0 = SystemAudioBuffer() }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
