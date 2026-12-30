import AppKit
import CoreGraphics
import IOKit.hidsystem
import ScreenCaptureKit

/// Each grant is tied to the main display and its original geometry. A new
/// display, sleep or a permission change requires new local consent.
@MainActor
final class MacDesktop: HostDesktop {
    private struct Scope: Equatable {
        let id = CGMainDisplayID()
        let bounds: CGRect
        let pixels: CGSize
        init() {
            bounds = CGDisplayBounds(id)
            let mode = CGDisplayCopyDisplayMode(id)
            pixels = CGSize(width: mode?.pixelWidth ?? CGDisplayPixelsWide(id),
                            height: mode?.pixelHeight ?? CGDisplayPixelsHigh(id))
        }
    }

    private var scope: Scope?
    private var filter: SCContentFilter?
    private var pointer = MacInput()
    private var controls = WindowControls()
    private var generation = UUID()

    var screenAllowed: Bool {
        CGPreflightScreenCaptureAccess() && (scope == nil || scope == Scope())
    }
    var inputAllowed: Bool { CGPreflightPostEventAccess() }
    var choices: PictureCapabilities { .jpeg }

    func begin() {
        scope = Scope()
        generation = UUID()
    }

    func updateControls(_ options: DesktopOptions) -> Bool? {
        guard let scope, screenAllowed, inputAllowed else { return nil }
        return controls.apply(options, bounds: scope.bounds)
    }

    func capture(_ settings: Picture) async throws -> Data {
        guard let scope, screenAllowed else { throw Problem.capture }
        let token = generation
        if filter == nil {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard token == generation, let display = content.displays.first(where: { $0.displayID == scope.id }),
                  screenAllowed, !Task.isCancelled else { throw Problem.capture }
            filter = SCContentFilter(display: display, excludingWindows: [])
        }
        guard let filter else { throw Problem.capture }
        let output = settings.resolution.fitted(scope.pixels)
        let config = SCStreamConfiguration()
        config.width = Int(output.width)
        config.height = Int(output.height)
        config.showsCursor = true
        config.capturesAudio = false
        config.captureMicrophone = false
        // Capture on demand. Every frame, including an unchanged desktop, has fresh
        // capture evidence. No second capture for the status item or idle clients.
        let frame = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard token == generation, screenAllowed, !Task.isCancelled,
              frame.width == config.width, frame.height == config.height else { throw Problem.capture }
        return try await FrameCodec.encode(frame)
    }

    func inject(_ event: RemoteInput) {
        guard let scope, inputAllowed, screenAllowed else { release(); return }
        pointer.post(event, bounds: scope.bounds)
    }

    func release() { if let scope { pointer.release(in: scope.bounds) } }

    func finish() {
        release()
        generation = UUID()
        filter = nil
        controls = WindowControls()
        scope = nil
    }
}

// USB HID usage to Mac virtual key. Layout-specific printable text is sent as Unicode.
enum MacKey {
    private static let codes: [CGKeyCode] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
        18, 19, 20, 21, 23, 22, 26, 28, 25, 29,
        36, 53, 51, 48, 49, 27, 24, 33, 30, 42, 10, 41, 39, 50, 43, 47, 44, 57,
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
        105, 107, 113, 114, 115, 116, 117, 119, 121, 124, 123, 125, 126
    ]
    static let modifiers: [CGKeyCode] = [59, 56, 58, 55, 62, 60, 61, 54]
    private static let flags: [CGEventFlags] = [.maskControl, .maskShift, .maskAlternate, .maskCommand]
    private static let sides = [
        NX_DEVICELCTLKEYMASK, NX_DEVICELSHIFTKEYMASK, NX_DEVICELALTKEYMASK, NX_DEVICELCMDKEYMASK,
        NX_DEVICERCTLKEYMASK, NX_DEVICERSHIFTKEYMASK, NX_DEVICERALTKEYMASK, NX_DEVICERCMDKEYMASK
    ]

    static func configure(_ event: CGEvent, for input: RemoteInput, keys: Set<Int>) {
        if input.kind == .keyDown || input.kind == .keyUp, let code = input.code, (224...231).contains(code) {
            event.type = .flagsChanged
        }
        // Rebuild from held remote keys only, preserving the side for modifier-only shortcuts.
        var modifiers = CGEventFlags()
        for code in keys where (224...231).contains(code) {
            modifiers.insert(flags[(code - 224) % 4])
            modifiers.insert(CGEventFlags(rawValue: UInt64(sides[code - 224])))
        }
        event.flags = modifiers
    }

    static func virtual(_ usage: Int) -> CGKeyCode? {
        if (224...231).contains(usage) { return modifiers[usage - 224] }
        if (4...82).contains(usage) { return codes[usage - 4] }
        return nil
    }

    static func usage(_ code: CGKeyCode) -> Int? {
        if let index = modifiers.firstIndex(of: code) { return index + 224 }
        return codes.firstIndex(of: code).map { $0 + 4 }
    }
}

private struct MacInput {
    private var held = HeldInput()
    private let source = CGEventSource(stateID: .privateState)

    mutating func release(in bounds: CGRect) {
        for event in held.releases() { emit(event, in: bounds) }
    }

    mutating func post(_ event: RemoteInput, bounds: CGRect) {
        guard held.accept(event) else { return }
        emit(event, in: bounds)
    }

    private func emit(_ input: RemoteInput, in bounds: CGRect) {
        let event: CGEvent?
        switch input.kind {
        case .down, .up, .move:
            guard let x = input.x, let y = input.y else { return }
            let location = CGPoint(x: bounds.minX + x * max(0, bounds.width - 1),
                                   y: bounds.minY + y * max(0, bounds.height - 1))
            let right = input.code == 1 || (input.kind == .move && held.buttons.contains(1))
            let type: CGEventType
            if input.kind == .down { type = right ? .rightMouseDown : .leftMouseDown }
            else if input.kind == .up { type = right ? .rightMouseUp : .leftMouseUp }
            else if held.buttons.isEmpty { type = .mouseMoved }
            else { type = right ? .rightMouseDragged : .leftMouseDragged }
            event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location,
                            mouseButton: right ? .right : .left)
        case .wheel:
            event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                            wheel1: Int32(input.code ?? 0), wheel2: 0, wheel3: 0)
        case .keyDown, .keyUp:
            guard let usage = input.code, let key = MacKey.virtual(usage) else { return }
            event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: input.kind == .keyDown)
        case .text:
            guard let text = input.text else { return }
            for scalar in text.unicodeScalars {
                let units = Array(scalar.utf16)
                for down in [true, false] {
                    let key = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    key?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    key?.flags = []
                    key?.post(tap: .cghidEventTap)
                }
            }
            return
        case .release: return
        }
        guard let event else { return }
        MacKey.configure(event, for: input, keys: held.keys)
        event.post(tap: .cghidEventTap)
    }
}
