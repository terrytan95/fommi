import ApplicationServices
import Foundation
import IOKit.hidsystem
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

@Test func twoFingerScrollTargetsTheTouchedPaneEvenWhenZoomed() {
    for scale in [1.0, 2.0] {
        var picture = PictureTransform()
        picture.zoom(by: scale, at: CGPoint(x: 0.5, y: 0.5))
        var direct = touch(ControlPreferences(), mode: .direct, picture: picture)
        let pair = [firstFinger, Finger(id: 2, position: .init(x: 60, y: 30))]
        _ = direct.update(pair)
        func shifted(_ y: CGFloat) -> [Finger] {
            pair.map { Finger(id: $0.id, position: CGPoint(x: $0.position.x, y: y)) }
        }
        let target = picture.imagePoint(CGPoint(x: 0.4, y: 0.3))
        let first = direct.update(shifted(18))
        #expect(first == [.init(kind: .move, x: target.x, y: target.y),
                          .init(kind: .wheel, x: target.x, y: target.y, code: -12)])
        #expect(direct.update(shifted(26)) == [.init(kind: .wheel, x: target.x, y: target.y, code: 8)])
        #expect(direct.picture == picture && direct.update([]).isEmpty)
        var pad = touch(ControlPreferences(), picture: picture)
        _ = pad.update(pair)
        #expect(pad.update(shifted(18)) == [.init(kind: .wheel, code: -12)])
        #expect(pad.picture == picture)
        if scale > 1 {
            var pan = touch(ControlPreferences(), mode: .direct, picture: picture)
            _ = pan.update(pair)
            let right = pair.map { Finger(id: $0.id, position: .init(x: $0.position.x + 10, y: 30)) }
            #expect(pan.update(right).isEmpty)
            #expect(pan.picture.offset.x == 0.1)
        }
        var viewer = TouchInteraction(first: firstFinger, size: pad.size, controls: pad.controls, mode: .direct,
                                      windows: false, pointer: RemotePointer(), picture: picture, canScroll: false)
        _ = viewer.update(pair)
        #expect(viewer.update(shifted(18)).isEmpty)
        #expect(viewer.picture.offset.y == (scale == 1 ? 0 : -0.12))
    }
}

@Test func scrollCoordinatesMustBeAPairInsideTheDesktop() throws {
    let input = RemoteInput(kind: .wheel, x: 0.4, y: 0.3, code: -12)
    let packet = try Packet(type: .input, input: input).encode()
    #expect(try Packet.parse(Data(packet.dropFirst(4))).input == input)
    #expect(input.valid && RemoteInput(kind: .wheel, code: 12).valid)
    #expect(!RemoteInput(kind: .wheel, x: 0.4, code: 12).valid)
    #expect(!RemoteInput(kind: .wheel, x: -0.1, y: 0.4, code: 12).valid)
    #expect(!RemoteInput(kind: .wheel, x: 0.4, y: .nan, code: 12).valid)
}

@Test func twoFingerClicksRequireTwoStationaryFingers() {
    let second = Finger(id: 2, position: .init(x: 60, y: 30))
    let moved = Finger(id: 1, position: .init(x: 34, y: 30))
    var pad = touch(ControlPreferences())
    #expect(pad.update([moved]).map(\.kind) == [.move])
    #expect(pad.update([moved, second]).isEmpty)
    #expect(pad.update([]).isEmpty)

    for tail in [[moved], [firstFinger, second], [Finger(id: 3, position: firstFinger.position)]] {
        var pair = touch(ControlPreferences())
        _ = pair.update([firstFinger, second])
        _ = pair.update([firstFinger])
        #expect(pair.update(tail).isEmpty)
        #expect(pair.update([]).isEmpty)
    }

    var rotate = touch(ControlPreferences())
    _ = rotate.update([firstFinger, second])
    #expect(rotate.update([Finger(id: 2, position: .init(x: 60, y: 20)),
                           Finger(id: 1, position: .init(x: 20, y: 40))]).isEmpty)
    #expect(rotate.update([]).isEmpty)
}

@Test func unevenScrollingDoesNotZoomThePicture() {
    var pad = touch(ControlPreferences())
    _ = pad.update([firstFinger, Finger(id: 2, position: .init(x: 20, y: 70))])
    let events = pad.update([Finger(id: 1, position: .init(x: 20, y: 45)),
                             Finger(id: 2, position: .init(x: 20, y: 93))])
    #expect(events == [.init(kind: .wheel, code: 19)])
    #expect(pad.picture == PictureTransform())
    for span in [50, 52, 54] {
        let half = CGFloat(span) / 2
        #expect(pad.update([Finger(id: 1, position: .init(x: 20, y: 69 - half)),
                            Finger(id: 2, position: .init(x: 20, y: 69 + half))]).isEmpty)
    }
    #expect(pad.picture.scale == 54.0 / 48)
    #expect(pad.update([]).isEmpty)
}

@Test func liftAppliesLastMotionBeforeHandoffAndRelease() {
    let other = Finger(id: 2, position: .init(x: 80, y: 30))
    let last = Finger(id: 1, position: .init(x: 30, y: 30))
    var pad = touch(ControlPreferences())
    #expect(pad.update([], ended: [last]).map(\.kind) == [.move])
    #expect(pad.pointer.point.x == 0.6)
    for secondary in [false, true] {
        var settings = ControlPreferences()
        settings.holdForSecondary = secondary
        var drag = touch(settings)
        var events = drag.hold()
        events += drag.update([other, firstFinger])
        events += drag.update([other], ended: [last])
        events += drag.update([], ended: [Finger(id: 2, position: .init(x: 75, y: 30))])
        #expect(events.map(\.kind) == [.down, .move, .move, .up])
        #expect(events.last?.code == (secondary ? 1 : 0))
        #expect(abs(drag.pointer.point.x - 0.55) < 0.00001)
        var held = HeldInput()
        for event in events {
            let accepted = held.accept(event)
            #expect(accepted)
        }
        #expect(held.releases().isEmpty && drag.update([]).isEmpty)
    }
}

@Test func mouseDragClampsToTheVisibleCropOnlyAfterPress() {
    let bounds = CGRect(x: 10, y: 20, width: 101, height: 101)
    let outside = CGPoint(x: -5, y: 140)
    #expect(Viewport.normalized(outside, in: bounds) == nil)
    let edge = Viewport.normalized(outside, in: bounds, dragging: true)
    #expect(edge == CGPoint(x: 0, y: 1))
    let picture = PictureTransform().fitting(.init(width: 2, height: 1))
    #expect(edge.map(picture.imagePoint) == CGPoint(x: 0.25, y: 1))
    #expect(Viewport.normalized(.init(x: 60.5, y: 70), in: bounds, dragging: true) == .init(x: 0.505, y: 0.5))
    #expect(Viewport.normalized(.init(x: CGFloat.nan, y: 20), in: bounds, dragging: true) == nil)
    #expect(Viewport.normalized(outside, in: .zero, dragging: true) == nil)
}

@Test func directDragStaysAtEdgeUntilFingerReturns() {
    var drag = touch(ControlPreferences(), mode: .direct)
    _ = drag.update([Finger(id: 1, position: .init(x: 120, y: 30))])
    #expect(drag.pointer.point.x == 1)
    _ = drag.update([Finger(id: 1, position: .init(x: 105, y: 30))])
    #expect(drag.pointer.point.x == 1)
    let events = drag.update([], ended: [Finger(id: 1, position: .init(x: 90, y: 30))])
    #expect(events.map(\.kind) == [.move, .up] && events.last?.x == 0.9)
}

@Test func liftDoesNotReplayHoldJitterOrScrollRounding() {
    let jitter = Finger(id: 1, position: .init(x: 23, y: 30))
    var held = touch(ControlPreferences())
    _ = held.update([jitter])
    _ = held.hold()
    #expect(held.update([], ended: [jitter]).map(\.kind) == [.up])

    var settings = ControlPreferences()
    settings.scrollingSpeed = 0.25
    var scroll = touch(settings)
    _ = scroll.update([firstFinger, Finger(id: 2, position: .init(x: 60, y: 30))])
    let moved = [Finger(id: 1, position: .init(x: 20, y: 36)), Finger(id: 2, position: .init(x: 60, y: 36))]
    #expect(scroll.update(moved) == [.init(kind: .wheel, code: 2)])
    #expect(scroll.update([], ended: moved).isEmpty)
}

@Test func fullscreenKeepsAspectAndMapsCornersAfterPanningAndRotation() throws {
    let desktop = CGSize(width: 1920, height: 1080)
    for size in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390),
                 CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)] {
        let viewport = Viewport(size: size, pixels: desktop, fill: true)
        #expect(viewport.bounds.size == size)
        var picture = PictureTransform().fitting(viewport.coverage)
        let zoom = picture.magnification
        #expect(abs(size.width * zoom.width / (size.height * zoom.height) - 16.0 / 9) < 0.00001)
        #expect(picture.canPan && picture.scale == 1)
        picture.pan(by: CGPoint(x: 10, y: 10))
        let corner = picture.imagePoint(.zero)
        #expect(corner.x < 0.00001 && corner.y < 0.00001)
        picture.pan(by: CGPoint(x: -10, y: -10))
        let opposite = picture.imagePoint(.init(x: 1, y: 1))
        #expect(opposite.x > 0.99999 && opposite.y > 0.99999)
        picture.center(on: CGPoint(x: 0.5, y: 0.5))
        #expect(abs(picture.offset.x) < 0.00001 && abs(picture.offset.y) < 0.00001)
        picture.center(on: .zero)
        #expect(picture.imagePoint(.zero).x < 0.00001 && picture.imagePoint(.zero).y < 0.00001)
        picture.reveal(.zero)
        let cursor = picture.viewPoint(.zero)
        #expect(cursor.x > -0.00001 && cursor.y > -0.00001)
        let anchor = CGPoint(x: 0.35, y: 0.42)
        let target = picture.imagePoint(anchor)
        picture.zoom(by: 1.8, at: anchor)
        let actual = picture.imagePoint(anchor)
        #expect(hypot(target.x - actual.x, target.y - actual.y) < 0.00001)
        let fit = Viewport(size: size, pixels: desktop)
        #expect(PictureTransform().fitting(fit.coverage) == PictureTransform())
    }
}

@Test func fullscreenTouchUsesTheDrawnCropAndTwoFingersPanLocally() throws {
    let picture = PictureTransform().fitting(CGSize(width: 3, height: 1))
    let prefs = ControlPreferences()
    var direct = touch(prefs, mode: .direct, picture: picture)
    let click = try #require(direct.update([]).first)
    let horizontal = try #require(click.x)
    #expect(abs(horizontal - 0.4) < 0.00001)
    var pad = touch(prefs, mode: .trackpad, picture: picture)
    let moved = pad.update([Finger(id: 1, position: .init(x: 50, y: 30))])
    #expect(moved.count == 1 && abs(pad.pointer.point.x - 0.6) < 0.00001)
    var pan = touch(prefs, mode: .direct, picture: picture)
    let fingers = [firstFinger, Finger(id: 2, position: .init(x: 70, y: 30))]
    #expect(pan.update(fingers).isEmpty)
    let drag = fingers.map { Finger(id: $0.id, position: .init(x: $0.position.x + 20, y: 50)) }
    #expect(pan.update(drag).isEmpty)
    #expect(pan.picture.offset == CGPoint(x: 0.2, y: 0))
    #expect(pan.update([]).isEmpty)

    var hidden = picture
    hidden.center(on: .zero)
    var offscreen = touch(prefs, mode: .trackpad, picture: hidden)
    #expect(offscreen.update([]).isEmpty)
    #expect(offscreen.picture.viewPoint(offscreen.pointer.point).x <= 1)
    var scroll = touch(prefs, mode: .trackpad, picture: picture)
    _ = scroll.update(fingers)
    let vertical = fingers.map { Finger(id: $0.id, position: .init(x: $0.position.x, y: $0.position.y + 25)) }
    #expect(scroll.update(vertical).first?.kind == .wheel)
    #expect(scroll.picture == picture)
    let croppedVertically = PictureTransform().fitting(CGSize(width: 1, height: 1.3))
    var landscape = touch(prefs, mode: .trackpad, picture: croppedVertically)
    _ = landscape.update(fingers)
    #expect(landscape.update(vertical).first?.kind == .wheel)
    #expect(landscape.picture == croppedVertically)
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
    for scale in [1.15, 1.38, 4.25] {
        var edge = PictureTransform()
        edge.zoom(by: scale, at: .zero)
        edge.pan(by: CGPoint(x: 10, y: -10))
        let point = edge.imagePoint(CGPoint(x: -CGFloat.ulpOfOne, y: 1 + CGFloat.ulpOfOne))
        #expect(RemoteInput(kind: .up, x: point.x, y: point.y, code: 0).valid)
    }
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
    store.update(first, phase: .active)
    let token = try #require(store.model.session.begin(UUID(), preferences: Picture()))
    store.update(other, phase: .active)
    store.update(other, phase: .background)
    #expect(store.inputOwner == first && store.model.session.key == token)
    store.update(first, phase: .active, disappearing: true)
    store.update(first, phase: .inactive)
    #expect(store.inputOwner == first && store.model.session.key == token)
    store.update(first, phase: .inactive, disappearing: true)
    #expect(store.inputOwner == nil && store.model.session.key == nil)
    store.update(other, phase: .active)
    #expect(store.inputOwner == other)
    store.update(other, phase: .background)
    #expect(store.inputOwner == nil)
}

@Test func keyboardDraftCommitsOnlyFinalText() {
    #expect(KeyboardDraft().isEmpty)
    #expect(KeyboardDraft().commit == nil)
    #expect(!KeyboardDraft(composing: true).isEmpty)
    #expect(KeyboardDraft(text: "你好 ni", composing: true).commit == nil)
    for text in ["你好，World！", "繁體中文", "a  b ", "e\u{301}🙂", String(repeating: "好", count: 170) + "OK"] {
        #expect(KeyboardDraft(text: text).commit == RemoteInput(kind: .text, text: text))
    }
    for text in ["a\nb", "\t", String(repeating: "好", count: 171)] {
        let draft = KeyboardDraft(text: text)
        #expect(!draft.isEmpty && draft.commit == nil)
    }
}

@Test func simultaneousHardwareKeysBracketLettersWithModifiers() {
    for modifier in 224...231 {
        let down = RemoteInput.keyEvents([6, 222, modifier], down: true)
        let up = RemoteInput.keyEvents([modifier, 6, 222], down: false)
        #expect(down + up == RemoteInput.chord(6, modifiers: [modifier]))
        var held = HeldInput()
        for event in down + up {
            let accepted = held.accept(event)
            #expect(accepted)
        }
        #expect(held.releases().isEmpty)
    }
}

@Test func macKeyboardShortcutsPreserveBothModifierSides() throws {
    let source = try #require(CGEventSource(stateID: .privateState))
    let sides = [NX_DEVICELCTLKEYMASK, NX_DEVICELSHIFTKEYMASK, NX_DEVICELALTKEYMASK, NX_DEVICELCMDKEYMASK,
                 NX_DEVICERCTLKEYMASK, NX_DEVICERSHIFTKEYMASK, NX_DEVICERALTKEYMASK, NX_DEVICERCMDKEYMASK]
    var held = HeldInput()
    for usage in 224...231 {
        let key = try #require(MacKey.virtual(usage))
        for input in RemoteInput.chord(usage) {
            let accepted = held.accept(input)
            #expect(accepted)
            let down = input.kind == .keyDown
            let event = try #require(CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down))
            MacKey.configure(event, for: input, keys: held.keys)
            #expect(event.type == .flagsChanged)
            let deviceBits = event.flags.rawValue & 0xffff
            #expect(deviceBits == (down ? UInt64(sides[usage - 224]) : 0))
        }
    }
    let letter = try #require(CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true))
    MacKey.configure(letter, for: .init(kind: .keyDown, code: 4), keys: [227, 231, 4])
    #expect(letter.type == .keyDown && letter.flags.contains(.maskCommand))
    #expect(letter.flags.rawValue & 0xffff == UInt64(NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK))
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

@Test func pinchAndPanShareTheMovingMidpoint() {
    var state = touch(ControlPreferences())
    func fingers(_ x: CGFloat, _ y: CGFloat, _ span: CGFloat) -> [Finger] {
        [Finger(id: 1, position: .init(x: x - span / 2, y: y)),
         Finger(id: 2, position: .init(x: x + span / 2, y: y))]
    }
    _ = state.update(fingers(50, 50, 30))
    #expect(state.update(fingers(60, 55, 60)).isEmpty)
    #expect(state.picture.scale == 2)
    let point = state.picture.imagePoint(.init(x: 0.6, y: 0.55))
    #expect(abs(point.x - 0.5) < 0.001 && abs(point.y - 0.5) < 0.001)
    #expect(state.update(fingers(40, 50, 60)).isEmpty)
    #expect(state.picture.offset.x < 0)
    #expect(state.update(fingers(50, 50, 30)).isEmpty)
    #expect(state.picture.scale == 1 && state.picture.offset == .zero)
    #expect(state.update([]).isEmpty)
}
