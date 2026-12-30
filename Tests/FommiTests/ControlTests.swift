import ApplicationServices
import Foundation
import Testing
@testable import Fommi

private typealias Finger = TouchInteraction.Finger
private let firstFinger = Finger(id: 1, position: CGPoint(x: 20, y: 30))

private func touch(_ controls: ControlPreferences, mode: ControlPreferences.Touch = .trackpad,
                   picture: PictureTransform = PictureTransform()) -> TouchInteraction {
    TouchInteraction(first: firstFinger, size: CGSize(width: 100, height: 100), controls: controls,
                     mode: mode, windows: false, pointer: RemotePointer(), picture: picture)
}

@Test func directAndRelativeInputHaveDifferentButtonSequences() throws {
    var settings = ControlPreferences()
    settings.touch = .trackpad
    settings.trackingSpeed = 2
    #expect(settings.touchMode(pointerConnected: true, external: false) == .trackpad)
    settings.directWithPointer = true
    #expect(settings.touchMode(pointerConnected: true, external: false) == .direct)
    #expect(settings.touchMode(pointerConnected: true, external: true) == .trackpad)
    var relative = touch(settings)
    let moved = Finger(id: 1, position: CGPoint(x: 30, y: 40))
    let events = relative.update([moved])
    #expect(events.map(\.kind) == [.move] && relative.pointer.point == CGPoint(x: 0.7, y: 0.7))
    #expect(relative.update([]).isEmpty)
    var direct = touch(settings, mode: .direct)
    let drag = direct.update([moved])
    #expect(drag.map(\.kind) == [.down, .move] && drag.first?.code == 0)
    #expect(drag.first?.x == 0.2 && drag.first?.y == 0.3)
    #expect(direct.update([]).map(\.kind) == [.up])
    var tap = touch(settings)
    let click = tap.update([])
    #expect(click.map(\.kind) == [.down, .up] && click.allSatisfy { $0.x == 0.5 && $0.code == 0 })
}

@Test func holdingAndFingerHandoffNeverDuplicateDragEdges() {
    var settings = ControlPreferences()
    settings.holdForSecondary = false
    var drag = touch(settings)
    var sent = drag.hold()
    let other = Finger(id: 2, position: CGPoint(x: 80, y: 90))
    sent += drag.update([firstFinger, other])
    sent += drag.update([other])
    #expect(drag.pointer.point == CGPoint(x: 0.5, y: 0.5))
    sent += drag.update([Finger(id: 2, position: CGPoint(x: 85, y: 90))])
    sent += drag.update([])
    #expect(sent.map(\.kind) == [.down, .move, .up])
    #expect(sent.first?.code == 0 && sent.last?.code == 0)
    #expect(drag.update([]).isEmpty)
    var held = HeldInput()
    let accepted = held.accept(sent[0])
    #expect(accepted)
    #expect(held.releases().map(\.kind) == [.up])
    #expect(held.releases().isEmpty)
    settings.holdForSecondary = true
    var secondary = touch(settings)
    #expect(secondary.hold().first?.code == 1)
    #expect(secondary.hold().isEmpty)
    #expect(secondary.update([]).first?.code == 1)
}

@Test func twoFingersChooseOneGesture() {
    let first = firstFinger
    let second = Finger(id: 2, position: CGPoint(x: 60, y: 30))
    var tap = touch(ControlPreferences())
    #expect(tap.update([first, second]).isEmpty && tap.hold().isEmpty)
    #expect(tap.update([second]).isEmpty)
    let right = tap.update([])
    #expect(right.map(\.kind) == [.down, .up] && right.allSatisfy { $0.code == 1 })
    var settings = ControlPreferences()
    settings.scrollingSpeed = 1.5
    settings.naturalScrolling = false
    var scroll = touch(settings)
    _ = scroll.update([first, second])
    let shifted = [first, second].map { Finger(id: $0.id, position: CGPoint(x: $0.position.x, y: 40)) }
    #expect(scroll.update(shifted) == [RemoteInput(kind: .wheel, code: -15)])
    #expect(scroll.update([first]).isEmpty && scroll.update([]).isEmpty)
    #expect(settings.wheel(.infinity) == nil && settings.wheel(10000)?.code == -1200)
    var pinch = touch(settings)
    _ = pinch.update([first, second])
    let wider = [first, Finger(id: 2, position: CGPoint(x: 95, y: 30))]
    #expect(pinch.update(wider).isEmpty && pinch.picture.scale > 1)
    #expect(pinch.update([]).isEmpty)
    settings.pinch = .application
    var app = touch(settings)
    _ = app.update([first, second])
    #expect(app.update(wider) == RemoteInput.chord(46, modifiers: [227]))
    #expect(app.picture.scale == 1 && app.update([]).isEmpty)
    #expect(pinch.pinch(by: 0.5, at: .zero, physical: true) == RemoteInput.chord(45, modifiers: [227]))
}

@Test func zoomKeepsAnchorAndMapsTouchBackToTheImage() throws {
    var picture = PictureTransform()
    let anchor = CGPoint(x: 0.3, y: 0.7)
    picture.zoom(by: 2, at: anchor)
    #expect(picture.scale == 2)
    #expect(picture.imagePoint(anchor) == anchor)
    let point = CGPoint(x: 0.6, y: 0.25)
    let restored = picture.imagePoint(picture.viewPoint(point))
    #expect(abs(restored.x - point.x) < 0.0001 && abs(restored.y - point.y) < 0.0001)
    var direct = touch(ControlPreferences(), mode: .direct, picture: picture)
    let target = try #require(direct.update([]).first)
    let expected = picture.imagePoint(CGPoint(x: 0.2, y: 0.3))
    #expect(target.x == expected.x && target.y == expected.y)
    picture.zoom(by: 90, at: anchor)
    #expect(picture.scale == 5)
    picture.pan(by: CGPoint(x: -99, y: 9))
    #expect(picture.offset == CGPoint(x: -2, y: 2))
    picture.zoom(by: 0.01, at: .zero)
    #expect(picture == PictureTransform())
}

@MainActor @Test func controlSettingsAreDurableAndDemoDoesNotWrite() throws {
    let suite = "dev.terrytan.Fommi.controls." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: store)
    #expect(!model.controls.externalDisplay && !model.controls.fillWindows && !model.controls.keyboardForText)
    model.controls.touch = .trackpad
    model.controls.voice = .skydive
    model.controls.skydiveShortcut = .controlSpace
    model.controls.naturalScrolling = false
    let demo = Workspace(demoAt: .now)
    demo.controls.touch = .direct
    demo.controls.fillWindows = true
    #expect(Workspace(storage: store).controls == model.controls)
    #expect(store.data(forKey: Workspace.storageKey) == nil)
    var bad = ControlPreferences()
    bad.trackingSpeed = -1
    let damaged = try JSONEncoder().encode(bad)
    store.set(damaged, forKey: Workspace.controlsKey)
    let preserved = Workspace(storage: store)
    #expect(preserved.controlsError && preserved.controls == ControlPreferences() && !preserved.storageError)
    preserved.controls.fillWindows = true
    #expect(store.data(forKey: Workspace.controlsKey) == damaged)
}

@MainActor @Test func anotherWindowCannotStealOrEndAnActiveController() throws {
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let store = ControllerStore(model: Workspace(storage: defaults))
    let first = UUID(), other = UUID()
    store.claim(first)
    let token = try #require(store.model.session.begin(UUID(), preferences: Picture()))
    store.claim(other)
    store.release(other)
    #expect(store.inputOwner == first && store.model.session.key == token)
    store.release(first)
    #expect(store.inputOwner == nil && store.model.session.key == nil)
    store.claim(other)
    #expect(store.inputOwner == other)
}

@MainActor @Test func windowScopeAndEditableRolesAreBounded() {
    #expect(WindowControls.isText(role: kAXTextFieldRole, subrole: nil, enabled: true))
    #expect(!WindowControls.isText(role: kAXTextFieldRole, subrole: kAXSecureTextFieldSubrole, enabled: true))
    #expect(!WindowControls.isText(role: kAXTextAreaRole, subrole: nil, enabled: false))
    #expect(!WindowControls.isText(role: kAXButtonRole, subrole: nil, enabled: true))
    let display = CGRect(x: 0, y: 0, width: 1200, height: 800)
    #expect(WindowControls.inScope(CGRect(x: 30, y: 30, width: 100, height: 200), display: display))
    #expect(!WindowControls.inScope(CGRect(x: 1180, y: 40, width: 500, height: 300), display: display))
    for shortcut in ControlPreferences.Shortcut.allCases {
        var held = HeldInput()
        for event in shortcut.events {
            let accepted = held.accept(event)
            #expect(event.valid && accepted)
        }
        #expect(held.releases().isEmpty)
    }
}
