import GameController
import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var fullScreenPicture = false
}

struct RemoteSurface: UIViewRepresentable {
    @Environment(\.fullScreenPicture) private var fullScreenPicture
    let model: Workspace
    var externalTrackpad = false
    var coverage = CGSize(width: 1, height: 1)

    func makeUIView(context: Context) -> TouchSurface {
        let view = TouchSurface()
        view.isMultipleTouchEnabled = true
        view.installGestures()
        return view
    }

    func updateUIView(_ view: TouchSurface, context: Context) {
        view.localPinch = fullScreenPicture
        view.bind(model, external: externalTrackpad, coverage: coverage)
    }

    static func dismantleUIView(_ view: TouchSurface, coordinator: ()) { view.cancelInput() }
}

final class TouchSurface: UIView, UIGestureRecognizerDelegate {
    private weak var model: Workspace?
    var localPinch = false
    private var external = false
    private var coverage = CGSize(width: 1, height: 1)
    private var stream: StreamKey?
    private var touchesByID: [Int: CGPoint] = [:]
    private var gesture: TouchInteraction?
    private var hold: Task<Void, Never>?
    private var pointerButton: Int?
    private var physicalPinch: TouchInteraction?
    private var acquiredFocus = false
    private var lastSize = CGSize.zero
    override var canBecomeFirstResponder: Bool { true }

    func bind(_ model: Workspace, external: Bool, coverage: CGSize) {
        let focused = model.session.focused
        if (acquiredFocus && !focused) || self.model !== model || self.external != external || stream != model.session.key ||
            self.coverage != coverage || model.panel != nil || model.session.phase != .connected {
            cancelInput()
        }
        self.model = model
        self.external = external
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
        guard window?.windowScene?.activationState == .foregroundActive,
              let model, model.panel == nil, model.canvas, model.session.key == stream,
              model.session.phase == .connected, model.session.media.currentDisplay(at: .now) != nil else { return nil }
        return model
    }

    private func focus() {
        guard let model = active, model.session.canControl else { return }
        if acquiredFocus && !model.session.focused { cancelInput() }
        guard isFirstResponder || becomeFirstResponder() else { return }
        model.session.focus()
        acquiredFocus = model.session.focused
    }

    func cancelInput() {
        acquiredFocus = false
        hold?.cancel()
        hold = nil
        gesture = nil
        physicalPinch = nil
        touchesByID.removeAll()
        pointerButton = nil
        if let model, stream == model.session.key, model.session.focused { model.session.blur() }
    }

    private func start(_ point: CGPoint, id: Int, model: Workspace) -> TouchInteraction {
        let mode = model.controls.touchMode(pointerConnected: !GCMouse.mice().isEmpty, external: external)
        var controls = model.controls
        if localPinch || !model.session.canControl { controls.pinch = .picture }
        return TouchInteraction(first: .init(id: id, position: point), size: bounds.size, controls: controls,
                                mode: mode, windows: model.library.computer(model.session.target)?.kind == .pc,
                                pointer: model.session.pointer, picture: model.session.transform.fitting(coverage))
    }

    private func apply(_ events: [RemoteInput], state: TouchInteraction) {
        guard let model = active else { cancelInput(); return }
        if state.picture != model.session.transform { model.session.transform = state.picture }
        guard model.session.canControl, model.session.focused else { return }
        model.session.pointer = state.pointer
        if !model.session.held.isEmpty && events.contains(where: { $0.kind == .keyDown }) { return }
        for event in events { model.viewer?.send(event) }
    }

    private func update() {
        guard var state = gesture else { return }
        let fingers = touchesByID.map { TouchInteraction.Finger(id: $0.key, position: $0.value) }
        let events = state.update(fingers)
        gesture = fingers.isEmpty ? nil : state
        apply(events, state: state)
        if fingers.isEmpty { hold?.cancel(); hold = nil }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let model = active, physicalPinch == nil else { return }
        focus()
        for touch in touches {
            let point = touch.location(in: self)
            if touch.type == .indirectPointer {
                guard gesture == nil, pointerButton == nil, model.session.focused else { continue }
                let button = event?.buttonMask.contains(.secondary) == true ? 1 : 0
                pointerButton = button
                mouse(.down, at: point, button: button)
                continue
            }
            guard pointerButton == nil else { continue }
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
                if pointerButton != nil { mouse(.move, at: point) }
            } else {
                let id = Int(bitPattern: ObjectIdentifier(touch))
                if touchesByID[id] != nil { touchesByID[id] = point }
            }
        }
        update()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if touch.type == .indirectPointer, let pointerButton {
                mouse(.up, at: touch.location(in: self), button: pointerButton)
                self.pointerButton = nil
            } else {
                touchesByID[Int(bitPattern: ObjectIdentifier(touch))] = nil
            }
        }
        update()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelInput() }

    private func mouse(_ kind: RemoteInput.Kind, at point: CGPoint, button: Int? = nil) {
        guard let model = active, model.session.canControl, model.session.focused,
              let unit = Viewport.normalized(point, in: bounds) else { cancelInput(); return }
        let mapped = model.session.transform.fitting(coverage).imagePoint(unit)
        model.session.pointer.point = mapped
        model.viewer?.send(.init(kind: kind, x: mapped.x, y: mapped.y, code: button))
    }

    @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
        guard gesture == nil, pointerButton == nil, physicalPinch == nil,
              recognizer.state == .began || recognizer.state == .changed,
              let model = active, model.session.canControl else { return }
        let point = recognizer.location(in: self)
        guard bounds.contains(point) else { return }
        if !model.session.focused || !isFirstResponder { focus() }
        if model.session.focused { mouse(.move, at: point) }
    }

    @objc private func wheel(_ recognizer: UIPanGestureRecognizer) {
        guard let model = active, gesture == nil, physicalPinch == nil else { return }
        if recognizer.state == .began { focus() }
        let delta = recognizer.translation(in: self).y
        recognizer.setTranslation(.zero, in: self)
        // UIKit already applies the hardware device's scrolling direction.
        let pixels = Int(min(1200, max(-1200, delta.rounded())))
        if pixels != 0 { model.viewer?.send(.init(kind: .wheel, code: pixels)) }
    }

    @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
        guard let model = active, gesture == nil, pointerButton == nil else { return }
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
        guard let model = active, model.session.focused else { return false }
        var handled = false
        for press in presses {
            guard let usage = press.key?.keyCode.rawValue else { continue }
            let input = RemoteInput(kind: down ? .keyDown : .keyUp, code: usage)
            guard input.valid else { continue }
            if down { model.session.press(usage) } else { model.session.release(usage) }
            model.viewer?.send(input)
            handled = true
        }
        return handled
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
