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
@Test func externalDisplayResignsWithTheControllerWithoutEndingTheStream() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let workspace = Workspace(storage: defaults)
    let store = ControllerStore(model: workspace)
    let owner = UUID(), other = UUID()
    store.update(owner, phase: .active)
    let session = workspace.session
    let key = try #require(session.begin(UUID(), preferences: Picture()))
    let now = ContinuousClock.now
    _ = session.receive(try frame(), token: key, identityVerified: true, inputAllowed: true, at: now)
    workspace.openSession()
    #expect(store.externalSource == nil)
    workspace.controls.externalDisplay = true
    let source = try #require(store.externalSource)
    #expect(source.owner == owner && source.stream == key)
    #expect(store.ownsPicture(nil, owner: owner, stream: key))
    let display = UUID()
    session.viewportPixels = CGSize(width: 1024, height: 768)
    store.setExternalPicture(true, id: display, source: source, at: now + .seconds(3))
    #expect(store.presentedID == nil && session.viewportPixels != nil)
    store.setExternalPicture(true, id: display, source: source, at: now)
    #expect(store.presentedID == display && session.viewportPixels == nil)
    #expect(store.ownsPicture(display, owner: owner, stream: key))
    #expect(!store.ownsPicture(display, owner: other, stream: key))
    #expect(!store.ownsPicture(nil, owner: owner, stream: key))
    session.viewportPixels = CGSize(width: 3840, height: 2160)
    session.focus()
    session.press(225)
    var releases = 0
    session.onBlur = { releases += 1 }
    store.update(other, phase: .inactive)
    #expect(session.focused && releases == 0)
    store.update(owner, phase: .inactive)
    #expect(!session.focused && session.held.isEmpty && releases == 1)
    #expect(store.externalSource == nil && store.presentedID == nil)
    #expect(!store.ownsPicture(display, owner: owner, stream: key))
    #expect(store.inputOwner == owner && session.key == key && session.canControl)
    store.setExternalPicture(false, id: display, source: source)
    #expect(session.viewportPixels == nil)
    store.setExternalPicture(true, id: display, source: source, at: now)
    #expect(store.presentedID == nil)
    store.update(owner, phase: .active)
    #expect(store.externalSource == source)
    #expect(store.ownsPicture(nil, owner: owner, stream: key))
    session.invalidate(key, reason: .reconnecting)
    #expect(store.externalSource == nil)
    let next = try #require(session.key)
    _ = session.receive(try frame(), token: next, identityVerified: true, inputAllowed: false)
    store.setExternalPicture(true, id: display, source: source)
    #expect(store.presentedID == nil && store.externalSource?.stream == next)
    #expect(!store.ownsPicture(nil, owner: owner, stream: key))
}

@MainActor
@Test func externalDisplayHandoffReleasesOnlyThePreviousInputSurface() throws {
    let session = Session(demo: false)
    let key = try #require(session.begin(UUID(), preferences: Picture()))
    _ = session.receive(try frame(), token: key, identityVerified: true, inputAllowed: true)
    let canvas = NSObject(), pad = NSObject()
    var releases = 0
    session.onBlur = { releases += 1 }
    session.focus(owner: ObjectIdentifier(canvas))
    session.press(225)
    session.focus(owner: ObjectIdentifier(pad))
    #expect(session.held.isEmpty && releases == 1)
    session.press(227)
    session.focus(owner: ObjectIdentifier(pad))
    session.blur(ifOwnedBy: ObjectIdentifier(canvas))
    #expect(session.focused && session.held == [227] && releases == 1)
    session.blur(ifOwnedBy: ObjectIdentifier(pad))
    #expect(!session.focused && session.held.isEmpty && releases == 2)
}

@MainActor
@Test func externalDisplayReplacementAndUnplugKeepDemoViewOnly() throws {
    let workspace = Workspace(demoAt: .now)
    let store = ControllerStore(model: workspace)
    store.update(UUID(), phase: .active)
    workspace.controls.externalDisplay = true
    workspace.connect(workspace.library.pinned[0].id)
    let source = try #require(store.externalSource)
    let first = UUID(), second = UUID()
    store.setExternalPicture(true, id: first, source: source)
    let session = workspace.session
    session.focus()
    #expect(!session.canControl && !session.focused)
    store.setExternalPicture(false, id: first, source: source)
    store.setExternalPicture(true, id: second, source: source)
    store.setExternalPicture(false, id: first, source: source)
    store.setExternalPicture(true, id: first, source: source)
    #expect(store.presentedID == second)
    #expect(!store.ownsPicture(first, owner: source.owner, stream: source.stream))
    store.setExternalPicture(false, id: second, source: source)
    #expect(store.presentedID == nil && workspace.canvas && session.key == source.stream)
    workspace.navigate(.all)
    #expect(store.externalSource == nil)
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
@Test func cancelledSwitchCannotEndTheCurrentSession() throws {
    let model = Workspace(demoAt: .now)
    let first = model.library.favorites[0], second = model.library.favorites[1]
    model.connect(first)
    let key = try #require(model.session.key)
    model.connect(second)
    #expect(model.selection == first)
    let cancelled = try #require(model.pendingSwitch)
    model.connect(model.library.computers[2].id)
    #expect(model.pendingSwitch?.id == cancelled.id)
    model.cancelSwitch(cancelled)
    model.connect(second)
    let next = try #require(model.pendingSwitch)
    model.confirmSwitch(cancelled)
    #expect(model.pendingSwitch?.id == next.id && model.session.key == key && model.canvas)
    model.session.invalidate(key, reason: .reconnecting)
    model.confirmSwitch(next)
    #expect(model.session.target == first && model.session.phase == .reconnecting)
    #expect(model.pendingSwitch == nil)
}

@MainActor
@Test func switchPreservesSessionWhenDestinationIsUnavailableOrChanges() throws {
    let model = Workspace(demoAt: .now)
    let first = model.library.favorites[0], second = model.library.favorites[1]
    model.connect(first)
    let key = try #require(model.session.key)
    let image = try #require(model.session.media.frame)
    model.connect(model.library.computers[2].id)
    model.confirmSwitch(try #require(model.pendingSwitch))
    #expect(model.canvas && model.session.key == key && model.session.media.frame === image)
    model.connect(second)
    let changed = try #require(model.pendingSwitch)
    model.library.update(second) { $0.addresses = ["changed.invalid"] }
    model.confirmSwitch(changed)
    #expect(model.session.key == key && model.session.media.frame === image)
    model.connect(second)
    model.pins[second] = try DeviceIdentity().credentials().fingerprint
    model.confirmSwitch(try #require(model.pendingSwitch))
    #expect(model.session.key == key && model.session.media.frame === image)
    model.connect(second)
    let interrupted = try #require(model.pendingSwitch)
    model.panel = .incoming
    #expect(model.pendingSwitch == nil)
    model.panel = nil
    model.confirmSwitch(interrupted)
    #expect(model.session.key == key)
    model.connect(second)
    model.library.roles.controller = false
    model.confirmSwitch(try #require(model.pendingSwitch))
    #expect(model.session.key == key && model.session.media.frame === image)
}

@Test func switchChoicesPreserveFavoriteAndRecentOrderWithoutRepeats() {
    var library = Library()
    let items = (0..<6).map { Computer(name: "PC", addresses: ["pc\($0).local"], kind: .pc) }
    library.computers = items
    for i in [0, 1, 2, 3] {
        library.update(items[i].id) { $0.lastUsed = Date(timeIntervalSince1970: Double(i)) }
    }
    library.favorites = [items[4].id, items[0].id, items[2].id]
    let choices = library.switchChoices(excluding: items[0].id)
    #expect(choices.favorites.map(\.id) == [items[4].id, items[2].id])
    #expect(choices.recent.map(\.id) == [items[3].id, items[1].id])
    #expect(choices.others == [items[5]])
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
    #expect(workspace.session.picture.applied?.rate == .sixty)
    #expect(workspace.session.picture.measuredFPS == nil)
    workspace.session.showPreview(true)
    #expect(workspace.session.preview === workspace.session.media.frame && !workspace.session.live)
    workspace.navigate(.all)
    #expect(!workspace.canvas && workspace.session.established)
    workspace.connect(second)
    let request = try #require(workspace.pendingSwitch)
    #expect(request.target.id == second && workspace.session.key == key)
    workspace.cancelSwitch(request)
    workspace.openSession(picture: true)
    #expect(workspace.canvas && workspace.pictureOpen && workspace.session.key == key)
    workspace.host.guests = [.init(name: "Test phone", canControl: true)]
    let previousUse = workspace.library.computer(second)?.lastUsed
    workspace.connect(second)
    let confirmed = try #require(workspace.pendingSwitch)
    workspace.confirmSwitch(confirmed)
    let newKey = try #require(workspace.session.key)
    workspace.confirmSwitch(confirmed)
    #expect(workspace.session.key == newKey && workspace.session.pending == second)
    #expect(!workspace.canvas && workspace.session.media.frame == nil && !workspace.session.canControl)
    #expect(workspace.session.key != key && workspace.session.preview == nil && workspace.host.guests.count == 1)
    #expect(workspace.library.computer(second)?.lastUsed == previousUse)
    workspace.deliverDemoFrame()
    #expect(workspace.canvas && workspace.session.target == second && workspace.selection == second)
    #expect(workspace.library.recent.first?.id == second && !workspace.session.canControl)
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
    #expect(normal.appearance == .system && normal.appearance.scheme == nil)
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
    #expect(normal.session.phase == .connecting && normal.library.recent.isEmpty)
    normal.disconnect(.cancelled)
    #expect(normal.session.key == nil && normal.library.recent.isEmpty)
    #expect(normal.library.computer(b.id)?.picture == nil)
    normal.library.update(a.id) { $0.lastUsed = .distantPast }
    normal.library.update(a.id) { $0.lastUsed = .now }
    #expect(normal.library.recent.map(\.id) == [a.id])
    normal.host.permissions[.input] = .available
    normal.paths[a.id] = .available(.lan, checkedAt: .now)
    let saved = try #require(defaults.data(forKey: Workspace.storageKey))
    normal.appearance = .dark
    #expect(normal.colorTheme == .mint)
    normal.colorTheme = .mistBlue
    let preview = Workspace(demoAt: .now, appearance: normal.appearance, colorTheme: normal.colorTheme)
    #expect(preview.colorTheme == .mistBlue)
    #expect(preview.appearance.scheme == .dark)
    preview.connect(preview.library.pinned[0].id)
    let frame = try #require(preview.session.media.frame)
    let key = try #require(preview.session.key)
    preview.colorTheme = .rose
    preview.appearance = .light
    #expect(preview.appearance.scheme == .light)
    #expect(preview.session.key == key && preview.session.media.frame === frame)
    preview.library.clearRecents()
    preview.shutdown()
    #expect(defaults.data(forKey: Workspace.storageKey) == saved)
    let loaded = Workspace(storage: defaults)
    #expect(loaded.setup == nil && loaded.paths.isEmpty && loaded.host.permissions.isEmpty)
    #expect(loaded.library == normal.library && loaded.appearance == .dark)
    #expect(loaded.colorTheme == .mistBlue)
    defaults.set("unknown", forKey: "Fommi.colorTheme")
    #expect(Workspace(storage: defaults).colorTheme == .mint)
    loaded.library.clearRecents()
    #expect(loaded.library.recent.isEmpty && loaded.library.favorites == [b.id, a.id])
    #expect(loaded.library.computer(a.id)?.picture == a.picture)
    defaults.set(Data([0xff]), forKey: Workspace.storageKey)
    let corrupt = Workspace(storage: defaults)
    corrupt.endSetup()
    #expect(corrupt.storageError && defaults.data(forKey: Workspace.storageKey) == Data([0xff]))
}

@MainActor @Test func thumbnailExpiresAndUpdatesAtMostFiveTimesPerSecond() throws {
    let session = Session(demo: false)
    let key = try #require(session.begin(UUID(), preferences: .init()))
    let old = try frame(), newer = try frame()
    let past = ContinuousClock.now - .seconds(4)
    session.showPreview(true)
    _ = session.receive(old, token: key, identityVerified: true, inputAllowed: false, at: past)
    #expect(!session.live && session.preview == nil)
    let start = ContinuousClock.now - .seconds(1)
    _ = session.receive(old, token: key, identityVerified: true, inputAllowed: false, at: start)
    _ = session.receive(newer, token: key, identityVerified: true, inputAllowed: false, at: start + .milliseconds(199))
    #expect(session.preview === old && session.media.frame === newer)
    _ = session.receive(newer, token: key, identityVerified: true, inputAllowed: false, at: start + .milliseconds(200))
    #expect(session.preview === newer)
    session.showPreview(false)
    #expect(session.preview == nil)
}

@Test func normalizedInputHitsEveryCornerAndRejectsLocalControls() {
    let fitted = Viewport(size: CGSize(width: 960, height: 800), pixels: CGSize(width: 1920, height: 1080)).bounds
    for (pt, expected) in [
        (CGPoint(x: 0, y: 130), CGPoint(x: 0, y: 0)),
        (CGPoint(x: 959, y: 130), CGPoint(x: 1, y: 0)),
        (CGPoint(x: 959, y: 669), CGPoint(x: 1, y: 1)),
        (CGPoint(x: 0, y: 669), CGPoint(x: 0, y: 1))
    ] { #expect(Viewport.normalized(pt, in: fitted) == expected) }
    #expect(Viewport.normalized(CGPoint(x: 920, y: 121), in: fitted) == nil)
    #expect(Viewport.normalized(CGPoint(x: 960, y: 340), in: fitted) == nil)
    #expect(Viewport.normalized(.zero, in: .zero) == nil)
    for code in Array(4...82) + Array(224...231) {
        #expect(MacKey.virtual(code).flatMap(MacKey.usage) == code)
    }
}

@Test func frameDecoderRejectsInvalidMediaAndBoundsPixelsBeforeDisplay() async throws {
    let image = try #require(CGContext(data: nil, width: 1281, height: 430, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let data = try await FrameCodec.encode(image)
    let valid = try await FrameCodec.decode(data, resolution: .fullHD)
    #expect(valid.width == 1281 && valid.height == 430)
    await #expect(throws: Problem.incompatible) { _ = try await FrameCodec.decode(data, resolution: .hd) }
    await #expect(throws: Problem.incompatible) { _ = try await FrameCodec.decode(Data([0x01]), resolution: .qhd) }
    #expect(Picture.Resolution.hd.fitted(CGSize(width: 1600, height: 1200)) == CGSize(width: 960, height: 720))
    #expect(Picture.Resolution.qhd.fitted(CGSize(width: 800, height: 600)) == CGSize(width: 800, height: 600))
}

@MainActor @Test func controlUsesLocalPointerAndSamplesFPSWithoutStaleFrames() throws {
    let session = Session(demo: false)
    let key = try #require(session.begin(UUID(), preferences: Picture()))
    let image = try frame()
    let now = ContinuousClock.now
    _ = session.receive(image, token: key, identityVerified: true, inputAllowed: true)
    session.remoteCursor = CursorPosition(x: 0.3, y: 0.8)
    #expect(session.canvasCursor == nil)
    #expect(session.receivedSize == CGSize(width: 4, height: 3))
    session.measure(60, token: key, at: now)
    session.measure(30, token: key, at: now + .milliseconds(9999))
    #expect(session.picture.measuredFPS == 60)
    session.measure(55, token: key, at: now + .seconds(10))
    #expect(session.picture.measuredFPS == 55)
    _ = session.receive(image, token: key, identityVerified: true, inputAllowed: false)
    #expect(session.canvasCursor == session.remoteCursor && session.canvasCursor != nil)
    session.invalidate(key, reason: .reconnecting)
    #expect(session.receivedSize == nil && session.canvasCursor == nil)
    let next = try #require(session.key)
    _ = session.receive(image, token: next, identityVerified: true, inputAllowed: true)
    session.measure(27, token: next, at: now + .seconds(11))
    session.measure(1, token: key, at: now + .seconds(30))
    #expect(session.picture.measuredFPS == 27)
}
