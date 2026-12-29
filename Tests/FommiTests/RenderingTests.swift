import CoreGraphics
import Foundation
import Testing
@testable import Fommi

@MainActor
@Test func demoFrameCoversEntireViewport() throws {
    let computer = Computer(name: "Test", addresses: ["test.invalid"], kind: .desktop)
    let frame = try #require(DemoDesktop.render(for: computer, resolution: .fullHD))
    let mask = try #require(CGContext(data: nil, width: 144, height: 90, bitsPerComponent: 8,
                                     bytesPerRow: 144 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    mask.draw(frame, in: CGRect(x: 0, y: 0, width: 144, height: 90))
    let bytes = try #require(mask.data)
    let rgba = UnsafeRawBufferPointer(start: bytes, count: 144 * 90 * 4)
    let holes = stride(from: 3, to: rgba.count, by: 4).count(where: { rgba[$0] < 250 })
    #expect(holes == 0)
}

@MainActor
@Test func demoResolutionChangesSharedPixelsButNeverInventsFPS() throws {
    let model = Workspace(demoAt: .now)
    model.connect(model.library.favorites[0])
    model.session.showPreview(true)
    let first = try #require(model.session.preview)
    #expect(first.width == 1920 && first.height == 1080)
    model.applyDemoPicture(.init(resolution: .auto, rate: .sixty))
    #expect(model.session.preview === first)
    model.applyDemoPicture(.init(resolution: .hd, rate: .sixty))
    let second = try #require(model.session.preview)
    #expect(second.width == 1280 && second.height == 720)
    #expect(model.session.picture.applied?.rate == .sixty)
    #expect(model.session.media.frame === second && model.session.picture.measuredFPS == nil)
    model.applyDemoPicture(.init(resolution: .qhd, rate: .sixty))
    #expect(model.session.preview === second && model.session.picture.status == .unsupported)
    model.applyDemoPicture(.init(resolution: .qhd, rate: .thirty))
    #expect(model.session.preview?.width == 2560 && model.session.preview?.height == 1440)
}
