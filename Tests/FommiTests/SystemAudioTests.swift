import AVFAudio
import Foundation
import ScreenCaptureKit
import Testing
@testable import Fommi

@Test func systemAudioRequiresNegotiationAndBoundedPCM() throws {
    let id = UUID().uuidString
    for json in [
        #"{"type":"grant","systemAudio":true}"#,
        #"{"type":"offer","systemAudio":false}"#,
        #"{"type":"audioRequest"}"#,
        #"{"type":"pull","audioID":"\#(id)"}"#,
        #"{"type":"audio","size":960}"#,
        #"{"type":"audioStop","audioID":"\#(id)","size":2}"#
    ] {
        #expect(throws: Problem.incompatible) { try Packet.parse(Data(json.utf8)) }
    }
    for count in [-1, 0, 1, 959, 3842, Int.max] {
        let json = #"{"type":"audio","audioID":"\#(id)","size":\#(count)}"#
        #expect(throws: Problem.incompatible) { try Packet.parse(Data(json.utf8)) }
    }
    let json = #"{"type":"audio","audioID":"\#(id)","size":960}"#
    let packet = try Packet.parse(Data(json.utf8))
    #expect(throws: Problem.incompatible) { try packet.encode(body: Data(count: 958)) }
    #expect(Packet.offer(.jpeg).systemAudio == nil)
    #expect(try Packet.parse(Data(#"{"type":"offer","systemAudio":true}"#.utf8)).systemAudio == true)
}

func testAudioPCM(_ value: Float, frames: Int = 480, rate: Double = 48_000) throws -> Data? {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    let block = try CMBlockBuffer(length: frames * 4)
    try Array(repeating: value, count: frames).withUnsafeBytes { try block.replaceDataBytes(with: $0) }
    let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)),
                                    presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
    let sample = try CMSampleBuffer(dataBuffer: block, formatDescription: format.formatDescription,
                                    numSamples: frames, sampleTimings: [timing], sampleSizes: [4])
    return SystemAudioFeed.encode(sample)
}

@Test func systemAudioCapturesOnlySystemOutputAndDropsOldPCM() throws {
    let config = SystemAudioFeed.configuration()
    #expect(config.capturesAudio && !config.captureMicrophone && config.excludesCurrentProcessAudio)
    #expect(config.sampleRate == 48_000 && config.channelCount == 1)
    #expect(try testAudioPCM(1, rate: 44_100) == nil)
    #expect(try testAudioPCM(1, frames: 2048)?.count == 4096)
    #expect(try testAudioPCM(1, frames: 4801) == nil)
    #expect(try testAudioPCM(.nan) == Data(count: 960))
    let first = try #require(try testAudioPCM(-2))
    let last = try #require(try testAudioPCM(2))
    var buffer = SystemAudioBuffer()
    buffer.append(first)
    var output = [Float](repeating: 0, count: 512)
    output.withUnsafeMutableBufferPointer { buffer.render($0) }
    #expect(buffer.count == 480 && output.allSatisfy { $0 == 0 })
    for _ in 0..<10 { buffer.append(last) }
    #expect(buffer.count == 4800)
    output.withUnsafeMutableBufferPointer { buffer.render($0) }
    #expect(output.allSatisfy { (0.99...1).contains($0) })
    #expect(buffer.count == 4288)
}
