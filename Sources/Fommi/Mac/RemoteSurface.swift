import AppKit
import SwiftUI

struct RemoteSurface: NSViewRepresentable {
    let model: Workspace

    func makeNSView(context: Context) -> CanvasResponder {
        let responder = CanvasResponder()
        responder.model = model
        return responder
    }

    func updateNSView(_ view: CanvasResponder, context: Context) { view.model = model }
    static func dismantleNSView(_ view: CanvasResponder, coordinator: ()) { view.model?.session.blur() }
}

// Only the fitted image owns this responder. No global input tap or monitor.
final class CanvasResponder: NSView {
    weak var model: Workspace?
    private var tracking: NSTrackingArea?
    private var lastMove = ContinuousClock.now
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resignFirstResponder() -> Bool {
        model?.session.blur()
        return super.resignFirstResponder()
    }

    private var focused: Workspace? {
        guard let model, model.canvas, window?.isKeyWindow == true, window?.firstResponder === self,
              model.panel == nil, model.session.focused else { return nil }
        return model
    }

    private func pointer(_ event: NSEvent, _ kind: RemoteInput.Kind, button: Int? = nil) {
        let point = convert(event.locationInWindow, from: nil)
        guard let mapped = Viewport.normalized(point, in: bounds) else {
            if kind == .up || button != nil { model?.session.blur() }
            return
        }
        if kind == .down {
            guard window?.makeFirstResponder(self) == true else { return }
            model?.session.focus()
        } else if kind == .move {
            let now = ContinuousClock.now
            guard now - lastMove >= .milliseconds(8) else { return }
            lastMove = now
        }
        focused?.viewer?.send(.init(kind: kind, x: mapped.x, y: mapped.y, code: button))
    }

    override func mouseDown(with event: NSEvent) { pointer(event, .down, button: 0) }
    override func mouseUp(with event: NSEvent) { pointer(event, .up, button: 0) }
    override func mouseMoved(with event: NSEvent) { pointer(event, .move) }
    override func mouseDragged(with event: NSEvent) { pointer(event, .move, button: 0) }
    override func rightMouseDown(with event: NSEvent) { pointer(event, .down, button: 1) }
    override func rightMouseUp(with event: NSEvent) { pointer(event, .up, button: 1) }
    override func rightMouseDragged(with event: NSEvent) { pointer(event, .move, button: 1) }
    override func scrollWheel(with event: NSEvent) {
        let amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 20)
        focused?.viewer?.send(.init(kind: .wheel, code: Int(min(1200, max(-1200, amount.rounded())))))
    }

    private func key(_ code: Int, down: Bool) {
        guard let model = focused else { return }
        if down { model.session.press(code) }
        else { model.session.release(code) }
        model.viewer?.send(.init(kind: down ? .keyDown : .keyUp, code: code))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { model?.session.blur(); return }
        guard let code = MacKey.usage(event.keyCode), focused != nil else { super.keyDown(with: event); return }
        key(code, down: true)
    }
    override func keyUp(with event: NSEvent) {
        if let code = MacKey.usage(event.keyCode) { key(code, down: false) }
    }
    override func flagsChanged(with event: NSEvent) {
        guard let code = MacKey.usage(event.keyCode), code >= 224, let model = focused else { return }
        let flag: NSEvent.ModifierFlags = [.control, .shift, .option, .command][(code - 224) % 4]
        key(code, down: event.modifierFlags.contains(flag) && !model.session.held.contains(code))
    }
}
