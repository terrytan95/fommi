import GameController
import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var fullScreenPicture = false
    @Entry var controllerID: UUID?
}

struct RemoteSurface: UIViewRepresentable {
    @Environment(\.fullScreenPicture) private var fullScreenPicture
    @Environment(\.controllerID) private var controllerID
    let model: Workspace
    var displayID: UUID?
    var coverage = CGSize(width: 1, height: 1)

    func makeUIView(context: Context) -> TouchSurface {
        let view = TouchSurface()
        view.isMultipleTouchEnabled = true
        view.installGestures()
        return view
    }

    func updateUIView(_ view: TouchSurface, context: Context) {
        view.localPinch = fullScreenPicture
        view.bind(model, owner: controllerID, displayID: displayID, coverage: coverage)
    }

    static func dismantleUIView(_ view: TouchSurface, coordinator: ()) { view.cancelInput() }
}

final class TouchSurface: UIView, UIGestureRecognizerDelegate {
    private weak var model: Workspace?
    private var owner: UUID?
    var localPinch = false
    private var displayID: UUID?
    private var coverage = CGSize(width: 1, height: 1)
    private var stream: StreamKey?
    private var touchesByID: [Int: CGPoint] = [:]
    private var gesture: TouchInteraction?
    private var hold: Task<Void, Never>?
    private var mousePress: (id: ObjectIdentifier, button: Int)?
    private var physicalPinch: TouchInteraction?
    private var acquiredFocus = false
    private var lastSize = CGSize.zero
    override var canBecomeFirstResponder: Bool { true }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        let center = NotificationCenter.default
        if let window {
            center.removeObserver(self, name: UIWindow.didResignKeyNotification, object: window)
            cancelInput()
        }
        if let newWindow {
            center.addObserver(self, selector: #selector(lostKeyWindow(_:)),
                               name: UIWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func lostKeyWindow(_ notification: Notification) { cancelInput() }

    func bind(_ model: Workspace, owner: UUID?, displayID: UUID?, coverage: CGSize) {
        let focused = model.session.focusOwner == ObjectIdentifier(self)
        if (acquiredFocus && !focused) || self.owner != owner || self.model !== model ||
            self.displayID != displayID || stream != model.session.key ||
            self.coverage != coverage || model.panel != nil || model.session.phase != .connected {
            cancelInput()
        }
        self.model = model
        self.owner = owner
        self.displayID = displayID
        self.coverage = coverage
        stream = model.session.key
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            if lastSize != .zero { cancelInput() }
            lastSize = bounds.size
        }
    }

    func installGestures() {
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheel(_:)))
        wheel.allowedScrollTypesMask = .all
        wheel.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        pinch.delegate = self
        [hover, wheel, pinch].forEach { addGestureRecognizer($0) }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        if gestureRecognizer is UIPinchGestureRecognizer { return event.type == .transform }
        return event.type == .scroll
    }

    private var active: Workspace? {
        let store = ControllerStore.shared
        guard let window, window.isKeyWindow, window.windowScene?.activationState == .foregroundActive,
              let model, store.model === model, model.panel == nil,
              store.ownsPicture(displayID, owner: owner, stream: stream),
              model.session.media.currentDisplay(at: .now) != nil else { return nil }
        return model
    }

    private var ownsFocus: Bool {
        isFirstResponder && model?.session.focusOwner == ObjectIdentifier(self)
    }

    private func focus() {
        guard let model = active, model.session.canControl else { return }
        if acquiredFocus && !ownsFocus { cancelInput() }
        guard isFirstResponder || becomeFirstResponder() else { return }
        model.session.focus(owner: ObjectIdentifier(self))
        acquiredFocus = ownsFocus
    }

    func cancelInput() {
        acquiredFocus = false
        hold?.cancel()
        hold = nil
        gesture = nil
        physicalPinch = nil
        touchesByID.removeAll()
        mousePress = nil
        if let model, stream == model.session.key { model.session.blur(ifOwnedBy: ObjectIdentifier(self)) }
    }

    private func start(_ point: CGPoint, id: Int, model: Workspace) -> TouchInteraction {
        let mode = model.controls.touchMode(pointerConnected: !GCMouse.mice().isEmpty, external: displayID != nil)
        var controls = model.controls
        if localPinch || !model.session.canControl { controls.pinch = .picture }
        return TouchInteraction(first: .init(id: id, position: point), size: bounds.size, controls: controls,
                                mode: mode, windows: model.library.computer(model.session.target)?.kind == .pc,
                                pointer: model.session.pointer, picture: model.session.transform.fitting(coverage),
                                canScroll: model.session.canControl)
    }

    private func apply(_ events: [RemoteInput], state: TouchInteraction) {
        guard let model = active, !model.session.canControl || ownsFocus else { cancelInput(); return }
        if state.picture != model.session.transform { model.session.transform = state.picture }
        guard model.session.canControl else { return }
        model.session.pointer = state.pointer
        if !model.session.held.isEmpty && events.contains(where: { $0.kind == .keyDown }) { return }
        for event in events {
            guard send(event, to: model) else { return }
        }
    }

    @discardableResult
    private func send(_ event: RemoteInput, to model: Workspace) -> Bool {
        guard model.viewer?.send(event) == true else { cancelInput(); return false }
        return true
    }

    private func update(ended: [TouchInteraction.Finger] = []) {
        guard var state = gesture else { return }
        let fingers = touchesByID.map { TouchInteraction.Finger(id: $0.key, position: $0.value) }
        let events = state.update(fingers, ended: ended)
        gesture = fingers.isEmpty ? nil : state
        apply(events, state: state)
        if fingers.isEmpty { hold?.cancel(); hold = nil }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model = active, physicalPinch == nil else { return }
        focus()
        guard !model.session.canControl || ownsFocus else { return }
        for touch in touches {
            let point = touch.location(in: self)
            if touch.type == .indirectPointer {
                guard gesture == nil, mousePress == nil, ownsFocus,
                      let mask = event?.buttonMask, mask == .primary || mask == .secondary else { continue }
                let button = mask == .secondary ? 1 : 0
                mousePress = (ObjectIdentifier(touch), button)
                mouse(.down, at: point, button: button)
                continue
            }
            guard mousePress == nil else { continue }
            let id = Int(bitPattern: ObjectIdentifier(touch))
            touchesByID[id] = point
            if gesture == nil {
                gesture = start(point, id: id, model: model)
                hold = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                    guard !Task.isCancelled, let self, var state = gesture, touchesByID.count == 1 else { return }
                    let events = state.hold()
                    gesture = state
                    apply(events, state: state)
                }
            }
        }
        update()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            if touch.type == .indirectPointer {
                if mousePress?.id == ObjectIdentifier(touch) { mouse(.move, at: point) }
            } else {
                let id = Int(bitPattern: ObjectIdentifier(touch))
                if touchesByID[id] != nil { touchesByID[id] = point }
            }
        }
        update()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        var ended: [TouchInteraction.Finger] = []
        for touch in touches {
            if touch.type == .indirectPointer {
                guard let mousePress, mousePress.id == ObjectIdentifier(touch) else { continue }
                mouse(.up, at: touch.location(in: self), button: mousePress.button)
                self.mousePress = nil
            } else {
                let id = Int(bitPattern: ObjectIdentifier(touch))
                if touchesByID.removeValue(forKey: id) != nil {
                    ended.append(.init(id: id, position: touch.location(in: self)))
                }
            }
        }
        update(ended: ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelInput() }

    private func mouse(_ kind: RemoteInput.Kind, at point: CGPoint, button: Int? = nil) {
        guard let model = active, model.session.canControl, ownsFocus,
              let unit = Viewport.normalized(point, in: bounds, dragging: mousePress != nil && kind != .down)
        else { cancelInput(); return }
        let mapped = model.session.transform.fitting(coverage).imagePoint(unit)
        model.session.pointer.point = mapped
        send(.init(kind: kind, x: mapped.x, y: mapped.y, code: button), to: model)
    }

    @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
        guard gesture == nil, mousePress == nil, physicalPinch == nil,
              recognizer.state == .began || recognizer.state == .changed,
              let model = active, model.session.canControl else { return }
        let point = recognizer.location(in: self)
        guard bounds.contains(point) else { return }
        if !ownsFocus { focus() }
        if ownsFocus { mouse(.move, at: point) }
    }

    @objc private func wheel(_ recognizer: UIPanGestureRecognizer) {
        let delta = recognizer.translation(in: self).y
        var remainder = CGPoint.zero
        defer { recognizer.setTranslation(remainder, in: self) }
        guard let model = active, gesture == nil, physicalPinch == nil, mousePress == nil, delta.isFinite,
              recognizer.state == .began || recognizer.state == .changed || recognizer.state == .ended else { return }
        if recognizer.state == .began { focus() }
        guard model.session.canControl, ownsFocus else { return }
        // UIKit already applies the hardware device's scrolling direction.
        let rounded = delta.rounded(.toNearestOrEven)
        remainder.y = delta - rounded
        let pixels = Int(min(1200, max(-1200, rounded)))
        if pixels != 0 { send(.init(kind: .wheel, code: pixels), to: model) }
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        guard let model = active, gesture == nil, mousePress == nil else { return }
        let point = recognizer.location(in: self)
        if recognizer.state == .began {
            focus()
            physicalPinch = start(point, id: 0, model: model)
        }
        guard var state = physicalPinch else { return }
        if recognizer.state == .changed {
            let events = state.pinch(by: recognizer.scale, at: point, physical: true)
            recognizer.scale = 1
            physicalPinch = state
            apply(events, state: state)
        } else if recognizer.state != .began { physicalPinch = nil }
    }

    private func keys(_ presses: Set<UIPress>, down: Bool) -> Bool {
        guard let model = active, ownsFocus else {
            if acquiredFocus { cancelInput() }
            return false
        }
        let events = RemoteInput.keyEvents(presses.compactMap { $0.key?.keyCode.rawValue }, down: down)
        for input in events {
            guard let usage = input.code else { continue }
            if down { model.session.press(usage) }
            else {
                guard model.session.held.contains(usage) else { continue }
                model.session.release(usage)
            }
            guard send(input, to: model) else { return true }
        }
        return !events.isEmpty
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !keys(presses, down: true) { super.pressesBegan(presses, with: event) }
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !keys(presses, down: false) { super.pressesEnded(presses, with: event) }
    }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        cancelInput()
        super.pressesCancelled(presses, with: event)
    }
    override func resignFirstResponder() -> Bool {
        cancelInput()
        return super.resignFirstResponder()
    }
}
