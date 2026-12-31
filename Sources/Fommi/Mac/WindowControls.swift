import AppKit
import ApplicationServices

// Owned by a single approved control session. No titles, field contents or app names are sent.
@MainActor
struct WindowControls {
    private var filled = [AXUIElement]()
    private var lastCheck: ContinuousClock.Instant?
    private var lastOptions: DesktopOptions?
    private var editing: Bool?

    mutating func apply(_ options: DesktopOptions, display: HostDisplay) -> Bool? {
        guard options.keyboardForText || options.fillWindows else { return nil }
        if options == lastOptions, let lastCheck, ContinuousClock.now - lastCheck < .milliseconds(240) {
            return editing
        }
        lastOptions = options
        lastCheck = .now
        editing = nil
        guard let (app, window, frame) = focusedWindow(in: display.bounds) else { return nil }
        if options.fillWindows, filled.count < 256, !filled.contains(where: { CFEqual($0, window) }) {
            filled.append(window)
            fill(window, frame: frame, display: display)
        }
        if options.keyboardForText {
            editing = false
            if let field = item(app, kAXFocusedUIElementAttribute),
               let owner = item(field, kAXWindowAttribute), CFEqual(owner, window),
               let role = attribute(field, kAXRoleAttribute) as? String {
                editing = Self.isText(role: role, subrole: attribute(field, kAXSubroleAttribute) as? String,
                                      enabled: attribute(field, kAXEnabledAttribute) as? Bool == true)
            }
        }
        return editing
    }

    static func isText(role: String, subrole: String?, enabled: Bool) -> Bool {
        enabled && subrole != kAXSecureTextFieldSubrole &&
            [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }

    static func inScope(_ frame: CGRect, display: CGRect) -> Bool {
        !frame.isEmpty && !display.isEmpty && display.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    func focusedWindow(in bounds: CGRect) -> (AXUIElement, AXUIElement, CGRect)? {
        guard AXIsProcessTrusted(), let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        guard AXUIElementSetMessagingTimeout(app, 0.06) == .success,
              let window = item(app, kAXFocusedWindowAttribute),
              let frame = rectangle(window), Self.inScope(frame, display: bounds) else { return nil }
        return (app, window, frame)
    }

    private func fill(_ window: AXUIElement, frame: CGRect, display: HostDisplay) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == display.id }),
              !frame.contains(display.bounds),
              attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              attribute(window, kAXMinimizedAttribute) as? Bool == false else { return }
        var movable = DarwinBoolean(false), resizable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &movable) == .success,
              AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &resizable) == .success,
              movable.boolValue, resizable.boolValue else { return }
        guard let area = display.visibleArea(frame: screen.frame, visible: screen.visibleFrame),
              display.isCurrent else { return }
        var origin = area.origin
        var size = area.size
        guard let position = AXValueCreate(.cgPoint, &origin), let dimensions = AXValueCreate(.cgSize, &size),
              AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position) == .success else { return }
        if AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, dimensions) != .success {
            var previous = frame.origin
            if let old = AXValueCreate(.cgPoint, &previous) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, old)
            }
        }
    }

    private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private func item(_ element: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attribute(element, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let child = value as! AXUIElement
        guard AXUIElementSetMessagingTimeout(child, 0.06) == .success else { return nil }
        return child
    }

    private func rectangle(_ window: AXUIElement) -> CGRect? {
        guard let position = attribute(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let dimensions = attribute(window, kAXSizeAttribute), CFGetTypeID(dimensions) == AXValueGetTypeID()
        else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(dimensions as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }
}
