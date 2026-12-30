import SwiftUI
import UIKit

struct RemoteSurface: UIViewRepresentable {
    let model: Workspace

    func makeUIView(context: Context) -> TouchSurface {
        let view = TouchSurface()
        view.model = model
        view.isMultipleTouchEnabled = true
        view.installGestures()
        return view
    }

    func updateUIView(_ view: TouchSurface, context: Context) { view.model = model }
    static func dismantleUIView(_ view: TouchSurface, coordinator: ()) { view.model?.session.blur() }
}

final class TouchSurface: UIView {
    weak var model: Workspace?
    override var canBecomeFirstResponder: Bool { true }

    func installGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(click(_:)))
        let right = UILongPressGestureRecognizer(target: self, action: #selector(secondary(_:)))
        let drag = UIPanGestureRecognizer(target: self, action: #selector(TouchSurface.drag(_:)))
        drag.maximumNumberOfTouches = 1
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(TouchSurface.scroll(_:)))
        scroll.minimumNumberOfTouches = 2
        tap.require(toFail: right)
        for gesture in [tap, right, drag, scroll] { addGestureRecognizer(gesture) }
    }

    private func focus() {
        guard model?.panel == nil else { return }
        _ = becomeFirstResponder()
        model?.session.focus()
    }

    private func send(_ kind: RemoteInput.Kind, at point: CGPoint, button: Int? = nil) {
        guard let mapped = Viewport.normalized(point, in: bounds) else {
            model?.session.blur()
            return
        }
        model?.viewer?.send(.init(kind: kind, x: mapped.x, y: mapped.y, code: button))
    }

    @objc private func click(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        focus()
        let point = gesture.location(in: self)
        send(.down, at: point, button: 0)
        send(.up, at: point, button: 0)
    }

    @objc private func secondary(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        focus()
        let point = gesture.location(in: self)
        send(.down, at: point, button: 1)
        send(.up, at: point, button: 1)
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            focus()
            let delta = gesture.translation(in: self)
            send(.down, at: CGPoint(x: point.x - delta.x, y: point.y - delta.y), button: 0)
        case .changed: send(.move, at: point)
        case .ended: send(.up, at: point, button: 0)
        case .failed, .cancelled: model?.session.blur()
        default: break
        }
    }

    @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began { focus() }
        if gesture.state == .cancelled { model?.session.blur(); return }
        let delta = gesture.translation(in: self).y
        gesture.setTranslation(.zero, in: self)
        model?.viewer?.send(.init(kind: .wheel, code: Int(max(-1200, min(1200, delta.rounded())))))
    }

    private func keys(_ presses: Set<UIPress>, down: Bool) -> Bool {
        guard let model, model.session.focused else { return false }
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
        model?.session.blur()
        super.pressesCancelled(presses, with: event)
    }
    override func resignFirstResponder() -> Bool {
        model?.session.blur()
        return super.resignFirstResponder()
    }
}
