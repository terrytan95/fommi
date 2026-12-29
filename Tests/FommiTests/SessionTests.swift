import CoreGraphics
import Foundation
import Testing
@testable import Fommi

private func frame() throws -> CGImage {
    try #require(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
}

@MainActor
@Test func cancellationAndScopeChangesRejectLateCallbacks() throws {
    let session = Session(demo: true)
    let target = UUID()
    let old = try #require(session.begin(target, preferences: Picture()))
    session.waitForApproval(old)
    #expect(session.phase == .waiting && !session.established)
    #expect(session.begin(target, preferences: Picture()) == nil)
    session.finish(old, reason: .cancelled)
    let active = try #require(session.begin(target, preferences: Picture()))
    let image = try frame()
    #expect(!session.receive(image, token: old, identityVerified: true, inputAllowed: false))
    #expect(!session.receive(image, token: active, identityVerified: false, inputAllowed: false))
    #expect(!session.established && session.media.frame == nil)
    #expect(session.receive(image, token: active, identityVerified: true, inputAllowed: false))
    #expect(!session.receive(image, token: active, identityVerified: true, inputAllowed: false))
    let pending = try #require(session.changePicture(.init(rate: .sixty), for: active))
    session.showPreview(true)
    #expect(session.preview === image && !session.live)
    session.invalidate(active, reason: .revoked)
    #expect(session.established && session.preview == nil && session.media.frame == nil)
    session.resolvePicture(pending, for: active, result: Picture(resolution: .hd, rate: .sixty))
    session.finish(old, reason: .lost)
    #expect(session.picture.applied == nil && session.phase == .revoked)
    #expect(!session.receive(image, token: active, identityVerified: true, inputAllowed: true))
    #expect(session.preview == nil && !session.canControl)
}

@MainActor
@Test func healthyStillFrameVisibilityAndInputRelease() throws {
    let session = Session(demo: false)
    let key = try #require(session.begin(UUID(), preferences: Picture()))
    let image = try frame()
    let clock = ContinuousClock.now
    _ = session.receive(image, token: key, identityVerified: true, inputAllowed: true, at: clock)
    #expect(session.preview == nil)
    session.focus()
    session.press(11)
    #expect(session.held == [11])
    session.showPreview(true)
    #expect(session.held.isEmpty && !session.focused)
    #expect(session.live && session.preview === image)
    session.showPreview(false)
    #expect(session.preview == nil && session.established)
    #expect(session.media.current(at: clock + .seconds(3)) == nil)
    session.confirmMedia(key, at: clock + .seconds(4))
    #expect(session.media.current(at: clock + .seconds(6)) === image)
    session.invalidate(key, reason: .reconnecting)
    session.showPreview(true)
    #expect(session.preview == nil && !session.live && session.held.isEmpty)
    let resumed = try #require(session.key)
    #expect(!session.receive(image, token: resumed, identityVerified: true, inputAllowed: false))
    #expect(!session.canControl && session.preview != nil)
    session.finish(resumed)
    #expect(session.media.frame == nil && session.preview == nil && !session.established)
}

@MainActor
@Test func menuAndCanvasRouteWithoutReconnecting() throws {
    let workspace = Workspace(demoAt: .now)
    let first = workspace.library.pinned[0].id
    let second = workspace.library.pinned[1].id
    let other = workspace.library.computers[2].id
    workspace.waitInDemo = true
    workspace.connect(first)
    let key = try #require(workspace.session.key)
    workspace.connect(first)
    #expect(workspace.session.key == key && !workspace.canvas && workspace.session.pending == first)
    workspace.deliverDemoFrame()
    #expect(workspace.canvas && workspace.session.established && workspace.session.preview == nil)
    workspace.session.showPreview(true)
    #expect(workspace.session.preview === workspace.session.media.frame && !workspace.session.live)
    workspace.navigate(.all)
    #expect(!workspace.canvas && workspace.session.established)
    workspace.connect(second)
    #expect(workspace.switchTarget == second && workspace.session.key == key)
    workspace.switchTarget = nil
    workspace.openSession(picture: true)
    #expect(workspace.canvas && workspace.pictureOpen && workspace.session.key == key)
    workspace.host.guests = [.init(name: "Test phone", canControl: true)]
    workspace.confirmSwitch(to: second)
    #expect(workspace.session.key != key && workspace.session.preview == nil && workspace.host.guests.count == 1)
    workspace.disconnect(.cancelled)
    let last = workspace.library.computer(other)?.lastUsed
    workspace.connect(other)
    #expect(workspace.session.problem == .unreachable && workspace.library.computer(other)?.lastUsed == last)
    #expect(workspace.needsQuitConfirmation && workspace.host.guests.count == 1)
    workspace.shutdown()
    #expect(!workspace.needsQuitConfirmation && workspace.session.media.frame == nil)
}

@Test func fitRejectsLetterboxingAndMapsCorners() {
    let source = CGSize(width: 1920, height: 1080)
    let viewport = Viewport(size: CGSize(width: 960, height: 800), pixels: source)
    #expect(viewport.bounds == CGRect(x: 0, y: 130, width: 960, height: 540))
    #expect(viewport.pixel(at: .init(x: 9, y: 129)) == nil)
    #expect(viewport.pixel(at: .init(x: 0, y: 130)) == .zero)
    #expect(viewport.pixel(at: .init(x: 959.7, y: 669.8)) == .init(x: 1919, y: 1079))
    #expect(viewport.pixel(at: .init(x: 960, y: 670)) == nil)
    let wide = Viewport(size: .init(width: 1500, height: 540), pixels: source)
    #expect(wide.pixel(at: .init(x: 269, y: 30)) == nil)
    #expect(wide.pixel(at: .init(x: 750, y: 270)) == .init(x: 960, y: 540))
}

@MainActor
@Test func persistenceIsolatedFromDemoAndTransientData() throws {
    let suite = "dev.terrytan.Fommi.tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let normal = Workspace(storage: defaults)
    #expect(normal.library.computers.isEmpty && normal.setup == .welcome)
    normal.endSetup()
    var a = Computer(name: "A", addresses: ["one.local"], kind: .pc)
    let b = Computer(name: "B", addresses: a.addresses, kind: .mini)
    a.picture = Picture(resolution: .hd)
    normal.saveComputer(a)
    normal.saveComputer(b)
    normal.library.toggleFavorite(a.id)
    normal.library.toggleFavorite(b.id)
    normal.library.moveFavorite(a.id, by: 1)
    normal.connect(a.id)
    #expect(normal.session.problem == .engineMissing && normal.library.recent.isEmpty)
    #expect(normal.library.computer(b.id)?.picture == nil)
    normal.library.update(a.id) { $0.lastUsed = .distantPast }
    normal.library.update(a.id) { $0.lastUsed = .now }
    #expect(normal.library.recent.map(\.id) == [a.id])
    normal.host.permissions[.input] = .available
    normal.paths[a.id] = .available(.lan, checkedAt: .now)
    let saved = try #require(defaults.data(forKey: Workspace.storageKey))
    let preview = Workspace(demoAt: .now)
    preview.connect(preview.library.pinned[0].id)
    preview.library.clearRecents()
    preview.shutdown()
    #expect(defaults.data(forKey: Workspace.storageKey) == saved)
    let loaded = Workspace(storage: defaults)
    #expect(loaded.setup == nil && loaded.paths.isEmpty && loaded.host.permissions.isEmpty)
    #expect(loaded.library == normal.library)
    loaded.library.clearRecents()
    #expect(loaded.library.recent.isEmpty && loaded.library.favorites == [b.id, a.id])
    #expect(loaded.library.computer(a.id)?.picture == a.picture)
    defaults.set(Data([0xff]), forKey: Workspace.storageKey)
    let corrupt = Workspace(storage: defaults)
    corrupt.endSetup()
    #expect(corrupt.storageError && defaults.data(forKey: Workspace.storageKey) == Data([0xff]))
}
