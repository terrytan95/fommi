import CoreVideo
import Foundation
import ScreenCaptureKit
import Testing
@testable import Fommi

func testScreenPixels(width: Int = 640, height: Int = 360) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let properties = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, properties, &buffer)
    try #require(status == kCVReturnSuccess)
    let pixels = try #require(buffer)
    try #require(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
    defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
    let base = try #require(CVPixelBufferGetBaseAddress(pixels))
    memset(base, 255, CVPixelBufferGetBytesPerRow(pixels) * height)
    return pixels
}

@Test func screenFeedKeepsOnlyTheNewestFrameAndStopsOnLostDisplay() async throws {
    let feed = ScreenFeed()
    let a = try testScreenPixels()
    let b = try testScreenPixels()
    feed.receive(.started, pixels: a)
    feed.receive(.complete, pixels: b)
    feed.receive(.idle, pixels: nil)
    let current = try #require(await feed.next())
    #expect(current.pixels === b)
    let data = try await current.jpeg()
    let decoded = try await FrameCodec.decode(data, resolution: .r640x360)
    #expect(decoded.width == 640 && decoded.height == 360)
    feed.receive(.idle, pixels: nil)
    let idle = try await feed.next()
    #expect(idle == nil)
    for state in [SCFrameStatus.blank, .suspended, .stopped] {
        let closed = ScreenFeed()
        closed.receive(.complete, pixels: a)
        closed.receive(state, pixels: nil)
        closed.receive(.complete, pixels: b)
        #expect(!closed.active)
        await #expect(throws: Problem.capture) { _ = try await closed.next() }
    }
    feed.close()
    await #expect(throws: Problem.capture) { _ = try await feed.next() }
}

@Test func mobileAutoFitsTheViewportAndOnlyRespondsToSustainedMotion() {
    var auto = MobilePictureTarget()
    let portrait = CGSize(width: 1179, height: 663)
    let landscape = CGSize(width: 1920, height: 1080)
    let full = Picture(resolution: .fullHD, rate: .sixty)
    func request(_ size: CGSize) -> Fommi.Picture {
        auto.request(Picture(), choices: .jpeg, viewport: size, aspect: 16.0 / 9)
    }
    #expect(request(landscape) == full)
    #expect(request(portrait) == Picture(resolution: .hd, rate: .sixty))
    #expect(auto.request(Picture(), choices: .legacy, viewport: portrait, aspect: 16.0 / 9).rate == .auto)
    #expect(auto.request(Picture(), choices: .jpeg, viewport: landscape, aspect: 1.6).resolution == .r1920x1200)
    #expect(auto.request(Picture(), choices: .jpeg, viewport: landscape, aspect: 4.0 / 3).resolution == .r2048x1536)
    for _ in 0..<5 { auto.observe(fps: 2, applied: full, continuous: false) }
    auto.observe(fps: 15, applied: full, continuous: true)
    #expect(request(landscape) == full)
    auto.observe(fps: 20, applied: full, continuous: true)
    let reduced = request(landscape)
    #expect(reduced == Picture(resolution: .r1600x900, rate: .sixty))
    let manual = Picture(resolution: .qhd, rate: .oneTwenty)
    #expect(auto.request(manual, choices: .jpeg, viewport: portrait, aspect: 1.5) == manual)
    #expect(auto.request(Picture(rate: .twenty), choices: .jpeg, viewport: portrait, aspect: 1.7).rate == .twenty)
    for _ in 0..<7 { auto.observe(fps: 56, applied: reduced, continuous: true) }
    #expect(request(landscape) == reduced)
    auto.observe(fps: 56, applied: reduced, continuous: true)
    #expect(request(landscape) == full)

    var meter = FrameMeter()
    let start = ContinuousClock.now
    _ = meter.receive(at: start)
    #expect(meter.receive(at: start + .seconds(1)) == 1 && !meter.continuous)
    for i in 1...50 { _ = meter.receive(at: start + .seconds(1) + .milliseconds(20 * i)) }
    #expect(meter.continuous)
}

@Test func autoHoldsResolutionAcrossSmallViewportFluctuations() {
    var target = MobilePictureTarget()
    func request(_ width: CGFloat) -> Fommi.Picture.Resolution {
        target.request(Picture(), choices: .jpeg, viewport: CGSize(width: width, height: width * 9 / 16),
                       aspect: 16.0 / 9).resolution
    }
    #expect(request(1920) == .fullHD)
    #expect(request(2100) == .qhd)
    for width: CGFloat in [2047, 2049, 2046] {
        #expect(request(width) == .qhd)
    }
    #expect(request(1920) == .fullHD)
}

@Test func autoIgnoresAspectRoundingBetweenCaptureSizes() {
    var target = MobilePictureTarget()
    func request(_ aspect: CGFloat) -> Fommi.Picture.Resolution {
        target.request(Picture(), choices: .jpeg, viewport: CGSize(width: 1920, height: 1920 / aspect),
                       aspect: aspect).resolution
    }
    // The same 2454 × 1444 desktop fitted into two different even-sized video frames.
    #expect(request(1834.0 / 1080) == .r1920x1200)
    #expect(request(1920.0 / 1128) == .r1920x1200)
    #expect(request(16.0 / 9) == .fullHD)
    #expect(request(4.0 / 3) == .r2048x1536)
}

@Test func fineDetailTracksZoomWithinRatePeerAndMotionLimits() {
    var target = MobilePictureTarget()
    let qhd = Picture(resolution: .qhd, rate: .thirty)
    let uhd = Picture(resolution: .r3840x2160, rate: .thirty)
    func request(_ width: CGFloat, choices: PictureCapabilities = .jpeg,
                 cap: Int = MobilePictureTarget.topTier) -> Fommi.Picture {
        target.request(Picture(rate: .thirty), choices: choices,
                       viewport: CGSize(width: width, height: width * 9 / 16),
                       aspect: 16.0 / 9, quality: .detail, maxTier: cap)
    }
    #expect(request(1920) == qhd)
    #expect(request(2330) == uhd)
    #expect(request(2320) == uhd)
    #expect(request(2200) == qhd)
    #expect(request(3840, cap: MobilePictureTarget.topTier - 1) == qhd)
    #expect(request(3840, choices: .init(pairs: [qhd, Picture(resolution: .r3840x2160, rate: .sixty)])) == qhd)
    for _ in 0..<2 { target.observe(fps: 15, applied: uhd, continuous: true) }
    #expect(request(3840) == qhd)
    for _ in 0..<8 { target.observe(fps: 30, applied: qhd, continuous: true) }
    #expect(request(3840) == uhd)
}

@Test func fineDetailFitsTallTextAndReleasesItsTierOnPresetChange() {
    var target = MobilePictureTarget()
    let viewport = CGSize(width: 2200, height: 1650)
    #expect(target.request(Picture(), choices: .jpeg, viewport: viewport, aspect: 4.0 / 3,
                           quality: .detail).resolution == .r3840x2160)
    let desktop = CGSize(width: 2048, height: 1152)
    #expect(target.request(Picture(), choices: .jpeg, viewport: desktop, aspect: 16.0 / 9,
                           quality: .detail).resolution == .qhd)
    #expect(target.request(Picture(), choices: .jpeg, viewport: desktop, aspect: 16.0 / 9,
                           quality: .balanced).resolution == .fullHD)
}

@Test func autoKeepsRetinaDetailDuringSparseScreenChanges() {
    var target = MobilePictureTarget()
    let viewport = CGSize(width: 2266, height: 1275)
    func request(_ preset: StreamQuality) -> Fommi.Picture.Resolution {
        target.request(Picture(), choices: .jpeg, viewport: viewport, aspect: 16.0 / 9,
                       quality: preset).resolution
    }
    #expect(request(.balanced) == .qhd)
    #expect(request(.detail) == .qhd)
    #expect(request(.economy) == .hd)
    #expect(request(.responsive) == .r1600x900)
    var meter = FrameMeter()
    let start = ContinuousClock.now
    for i in 0...25 { _ = meter.receive(at: start + .milliseconds(40 * i), refinement: true) }
    #expect(!meter.continuous)
    for i in 26...50 { _ = meter.receive(at: start + .milliseconds(40 * i)) }
    #expect(meter.continuous)
    let large = Picture(resolution: .qhd, rate: .sixty)
    for _ in 0..<2 { target.observe(fps: 25, applied: large, continuous: true) }
    #expect(request(.balanced) == .fullHD)
}

@Test func ultraHDRespectsCapsAndRecoversAfterSustainedMotion() {
    var target = MobilePictureTarget()
    let screen = CGSize(width: 3840, height: 2160)
    let uhd = Picture(resolution: .r3840x2160, rate: .sixty)
    let qhd = Picture(resolution: .qhd, rate: .sixty)
    func request(_ quality: StreamQuality, choices: PictureCapabilities = .jpeg) -> Fommi.Picture {
        target.request(Picture(), choices: choices, viewport: screen, aspect: 16.0 / 9,
                       quality: quality)
    }
    #expect(request(.balanced) == uhd && request(.detail) == uhd)
    #expect(uhd.resolution.title == "4K · 3840 × 2160")
    #expect(target.request(Picture(), choices: .jpeg, viewport: screen, aspect: 1.6) == uhd)
    #expect(request(.balanced, choices: PictureCapabilities(pairs: [qhd])) == qhd)
    #expect(request(.responsive).resolution == .r1600x900)
    #expect(request(.economy).resolution == .hd)
    for _ in 0..<4 { target.observe(fps: 1, applied: uhd, continuous: false) }
    #expect(request(.balanced) == uhd)
    for _ in 0..<2 { target.observe(fps: 30, applied: uhd, continuous: true) }
    #expect(request(.balanced) == qhd)
    let fixed = Picture(resolution: .r3840x2160, rate: .oneTwenty)
    #expect(target.request(fixed, choices: .jpeg, viewport: screen, aspect: 1.78) == fixed)
    for _ in 0..<8 { target.observe(fps: 58, applied: qhd, continuous: true) }
    #expect(request(.balanced) == uhd)
    #expect(uhd.resolution.fitted(CGSize(width: 5120, height: 2880)) == screen)
    #expect(uhd.resolution.fitted(CGSize(width: 1920, height: 1080)).width == 1920)
}

@Test func videoRejectsMissingKeyframesTruncationAndInBandParameterChanges() throws {
    let key = Data([0, 0, 0, 2, 0x65, 0xff])
    let delta = Data([0, 0, 0, 2, 0x41, 0xff])
    try VideoParameters.validate(key, codec: .h264, requireKey: true)
    try VideoParameters.validate(delta, codec: .h264, requireKey: false)
    #expect(throws: Problem.incompatible) { try VideoParameters.validate(delta, codec: .h264, requireKey: true) }
    for bytes in [Data(), key + delta, key.dropLast(), key + Data([0]), Data([0, 0, 0, 0, 5]),
                  Data([0, 0, 0, 2, 0x67, 1]), Data([0xff, 0xff, 0xff, 0xff, 5])] {
        #expect(throws: Problem.incompatible) { try VideoParameters.validate(bytes, codec: .h264, requireKey: false) }
    }
    #expect(!VideoParameters(sequence: Data(), picture: Data([0x68, 0])).valid)
    #expect(!VideoParameters(sequence: Data(repeating: 0x67, count: 1025), picture: Data([0x68, 0])).valid)
}

@Test func negotiatedVideoOnlyDowngradesAndRejectsInBandHEVCFormats() throws {
    #expect(Packet.Video.hevc.fallback == .h264 && Packet.Video.h264.fallback == .jpeg)
    #expect(Packet.Video.jpeg.fallback == nil && !Packet.Video.jpeg.supports(.h264))
    #expect(Packet.Video.hevc.supports(.jpeg) && !Packet.Video.h264.supports(.hevc))
    let key = Data([0, 0, 0, 3, 38, 1, 80])
    try VideoParameters.validate(key, codec: .hevc, requireKey: true)
    for type in [0, 1, 32, 33, 34, 45] {
        let nal = Data([0, 0, 0, 3, UInt8(type * 2), 1, 80])
        #expect(throws: Problem.incompatible) { try VideoParameters.validate(nal, codec: .hevc, requireKey: true) }
        if type < 2 {
            try VideoParameters.validate(nal, codec: .hevc, requireKey: false)
        } else {
            #expect(throws: Problem.incompatible) { try VideoParameters.validate(key + nal, codec: .hevc, requireKey: false) }
        }
    }
}

@Test func unsupportedVideoGeometryFallsBackToJPEG() async throws {
    let encoder = VideoEncoder(rate: .sixty)
    await encoder.prepare(width: 639, height: 359, preferred: .hevc)
    let frame = ScreenFrame(pixels: try testScreenPixels(width: 639, height: 359), received: .now)
    let sample = try await frame.encode(using: encoder)
    #expect(!encoder.available && sample.parameters == nil)
    let image = try await FrameCodec.decode(sample.bytes, resolution: .r640x360)
    #expect(image.width == 639 && image.height == 359)
}

@Test(.enabled(if: VideoEncoder.preferred(for: .h264) == .h264 && VideoDecoder.preferred.supports(.h264),
               "Requires a Mac with hardware H.264"))
func videoEncodesAndDecodesKeyAndDeltaFramesAndValidatesBounds() async throws {
    try await checkCodec(.h264)
}

@Test(.enabled(if: VideoEncoder.preferred(for: .hevc) == .hevc && VideoDecoder.preferred == .hevc,
               "Requires a Mac with hardware HEVC"))
func videoEncodesAndDecodesHEVCWithFormatChanges() async throws {
    try await checkCodec(.hevc)
}

@Test(.enabled(if: VideoEncoder.preferred(for: .hevc) == .hevc && VideoDecoder.preferred == .hevc,
               "Requires a Mac with hardware HEVC"))
func ultraHDHighRateRoundTrip() async throws {
    let encoder = VideoEncoder(rate: .oneTwenty)
    let decoder = VideoDecoder()
    let frame = ScreenFrame(pixels: try testScreenPixels(width: 3840, height: 2160), received: .now)
    await encoder.prepare(width: 3840, height: 2160, preferred: .hevc)
    for i in 0..<6 {
        let sample = try await frame.encode(using: encoder, percent: i < 3 ? 100 : 130, forceKey: i == 3)
        let params = try #require(sample.parameters)
        try #require(params.codec == .hevc)
        let image = try await decoder.decode(sample.bytes, parameters: params, resolution: .r3840x2160)
        #expect(image.width == 3840 && image.height == 2160)
    }
}

private func checkCodec(_ codec: Packet.Video) async throws {
    let decoder = VideoDecoder()
    for (w, h) in [(1280, 720), (800, 600)] {
        let frame = ScreenFrame(pixels: try testScreenPixels(width: w, height: h), received: .now)
        let encoder = VideoEncoder(rate: .sixty)
        let early = try await frame.encode(using: encoder)
        #expect(early.parameters == nil)
        await encoder.prepare(width: w, height: h, preferred: codec)
        for index in 0..<4 {
            let sample = try await frame.encode(using: encoder, forceKey: index == 2)
            let params = try #require(sample.parameters)
            if index == 2 {
                try VideoParameters.validate(sample.bytes, codec: codec, requireKey: true)
                _ = try await VideoDecoder().decode(sample.bytes, parameters: params, resolution: .hd)
            }
            try #require(params.codec == codec)
            let image = try await decoder.decode(sample.bytes, parameters: params, resolution: .hd)
            #expect(image.width == w && image.height == h)
            let buffer = try #require(image.pixels)
            #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
            let refiner = ScreenRefinement()
            _ = await refiner.update(frame, enabled: false, idle: false)
            let update = await refiner.update(frame, enabled: true, idle: true)
            let strip = try #require(update)
            let patch = try #require(strip.patch)
            let refined = try await patch.applying(strip.bytes, to: image)
            #expect(refined.width == w && refined.height == h)
            await #expect(throws: Problem.incompatible) {
                _ = try await decoder.decode(sample.bytes, parameters: params, resolution: .r640x360)
            }
        }
    }
}

@Test func tileStreamPreservesUnchangedRowsAndRejectsBadBounds() async throws {
    let refiner = ScreenRefinement()
    let original = try testScreenPixels()
    let updated = try testScreenPixels()
    try #require(CVPixelBufferLockBaseAddress(updated, []) == kCVReturnSuccess)
    let ptr = try #require(CVPixelBufferGetBaseAddress(updated))
    memset(ptr + CVPixelBufferGetBytesPerRow(updated) * 19, 32, 4 * 128)
    CVPixelBufferUnlockBaseAddress(updated, [])
    let base = ScreenFrame(pixels: original, received: .now)
    let step = ScreenFrame(pixels: updated, received: .now)
    let initial = await refiner.update(base, enabled: false, idle: false)
    #expect(initial == nil)
    let next = await refiner.update(step, enabled: true, idle: false)
    let packet = try #require(next)
    let strip = try #require(packet.patch)
    #expect(strip.row == 19 && strip.rows == 1)
    let same = try await strip.applying(packet.bytes, to: DisplayFrame(updated))
    #expect(same.pixels === updated)
    let different = try await strip.applying(packet.bytes, to: DisplayFrame(original))
    #expect(different.pixels !== original)
    let result = try #require(different.pixels)
    try #require(CVPixelBufferLockBaseAddress(result, .readOnly) == kCVReturnSuccess)
    defer { CVPixelBufferUnlockBaseAddress(result, .readOnly) }
    let pixels = try #require(CVPixelBufferGetBaseAddress(result))
    let stride = CVPixelBufferGetBytesPerRow(result)
    #expect(pixels.load(fromByteOffset: 19 * stride, as: UInt8.self) == 32)
    #expect(pixels.load(fromByteOffset: 20 * stride, as: UInt8.self) == 255)
    let still = await refiner.update(step, enabled: true, idle: true)
    #expect(still?.patch?.rows == 360)
    #expect(!FramePatch(width: Int.max, height: 360, row: 0, rows: 1).valid)
    #expect(!FramePatch(width: 640, height: 360, row: 355, rows: 6).valid)
    await #expect(throws: Problem.incompatible) {
        _ = try await strip.applying(Data([0]), to: different)
    }
}

@Test func refinementKeepsColorAndDetailAcrossRepeatedFrames() async throws {
    let pixels = try testScreenPixels()
    let frame = ScreenFrame(pixels: pixels, received: .now)
    let profile = CGColorSpace(name: CGColorSpace.displayP3)!
    CVBufferSetAttachment(pixels, kCVImageBufferCGColorSpaceKey, profile, .shouldPropagate)
    let refiner = ScreenRefinement()
    _ = await refiner.update(frame, enabled: false, idle: false)
    let idle = try #require(await refiner.update(frame, enabled: true, idle: true))
    let patch = try #require(idle.patch)
    let refined = try await patch.applying(idle.bytes, to: DisplayFrame(pixels))
    let result = try #require(refined.pixels)
    #expect(CVBufferHasAttachment(result, kCVImageBufferCGColorSpaceKey))
    // A complete sample may still have identical pixels just after an idle strip.
    let repeatFrame = await refiner.update(frame, enabled: true, idle: false)
    #expect(repeatFrame?.patch?.rows == 1)
}

@Test func denseStationaryScreenCanFinishLosslessRefinement() async throws {
    let pixels = try testScreenPixels(width: 1280, height: 720)
    try #require(CVPixelBufferLockBaseAddress(pixels, []) == kCVReturnSuccess)
    let base = try #require(CVPixelBufferGetBaseAddress(pixels))
    arc4random_buf(base, CVPixelBufferGetBytesPerRow(pixels) * 720)
    CVPixelBufferUnlockBaseAddress(pixels, [])
    let frame = ScreenFrame(pixels: pixels, received: .now)
    let refiner = ScreenRefinement()
    _ = await refiner.update(frame, enabled: false, idle: false)
    var row = 0
    for _ in 0..<12 where row < 720 {
        let strip = try #require(await refiner.update(frame, enabled: true, idle: true))
        let patch = try #require(strip.patch)
        #expect(patch.row == row && strip.bytes.count <= 512 * 1024)
        row += patch.rows
    }
    #expect(row == 720)
}
