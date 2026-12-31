import CoreGraphics
import Foundation
import Observation
import enum SwiftUI.ScenePhase

// Multiple display scenes must never create concurrent control or library writers.
@MainActor @Observable
final class ControllerStore {
    var model: Workspace {
        didSet { model.appLock = oldValue.appLock }
    }
    private(set) var inputOwner: UUID?
    private(set) var activeOwner: UUID?

    struct ExternalSource: Equatable {
        let owner: UUID
        let stream: StreamKey
    }

    var externalSource: ExternalSource? {
        guard !model.accessLocked, let activeOwner, model.canvas, model.controls.externalDisplay,
              model.session.phase == .connected, let key = model.session.key else { return nil }
        return ExternalSource(owner: activeOwner, stream: key)
    }

    private var presentation: (id: UUID, source: ExternalSource)?
    var presentedID: UUID? {
        guard let presentation, presentation.source == externalSource else { return nil }
        return presentation.id
    }

    func ownsPicture(_ displayID: UUID?, owner: UUID?, stream: StreamKey?) -> Bool {
        guard !model.accessLocked, let owner, activeOwner == owner, model.canvas, model.session.phase == .connected,
              model.session.key == stream else { return false }
        guard let presentation else { return displayID == nil }
        return presentation.id == displayID && presentation.source == externalSource
    }

    func setExternalPicture(_ visible: Bool, id: UUID, source: ExternalSource,
                            at now: ContinuousClock.Instant = .now) {
        if visible {
            guard presentation == nil, externalSource == source,
                  model.session.media.currentDisplay(at: now) != nil else { return }
        } else {
            guard presentation?.id == id else { return }
        }
        if model.session.key == source.stream {
            model.session.blur()
            model.session.viewportPixels = nil
        }
        presentation = visible ? (id, source) : nil
    }

    init(model: Workspace, appLock: AppLock? = nil) {
        self.model = model
        model.appLock = appLock
    }

    func canOpenDevice(in window: UUID) -> Bool {
        guard let lock = model.appLock else { return false }
        return activeOwner == window && !model.demo && !lock.isLocked && lock.operation == nil
    }

    func changeAppLock(to value: Bool, in window: UUID) {
        guard canOpenDevice(in: window) else { return }
        model.appLock?.change(to: value)
    }

    func update(_ id: UUID, phase: ScenePhase, disappearing: Bool = false) {
        if phase == .active, !disappearing, inputOwner == nil { inputOwner = id }
        guard inputOwner == id else { return }
        activeOwner = phase == .active && !disappearing ? id : nil
        model.controllerInactive = activeOwner == nil
        model.appLock?.setActive(activeOwner != nil)
        if activeOwner == nil { model.session.blur() }
        if phase != .active, let key = model.automaticClipboardSession,
           model.clipboardMarker?.key == key, model.clipboardMarker?.expires == nil {
            model.clipboardMarker?.expires = ContinuousClock.now + .seconds(60)
        }
        // A scanner can cover an active scene. An inactive scene can close before backgrounding.
        guard phase == .background || (disappearing && phase != .active) else { return }
        model.appLock?.background()
        if !model.demo, model.session.target != nil {
            let marker = model.clipboardMarker
            let resume = !disappearing && marker?.expires != nil && model.automaticClipboardSession == marker?.key
            model.disconnect(recovery: disappearing ? nil : model.viewer?.interruptedSession)
            if resume { model.clipboardMarker = marker }
        }
        model.invalidatePaths()
        // A pending trust request may still own the relay. Release the window, not the request.
        if model.codeAttempt?.trust != true || disappearing {
            model.tailnet.suspend()
            if model.panel == .pairingCode || model.pairingByCode || model.codeAttempt != nil { model.panel = nil }
        }
        inputOwner = nil
    }
}

struct ControlPreferences: Codable, Equatable, Sendable {
    enum Touch: String, Codable { case direct, trackpad }
    enum Pinch: String, Codable { case picture, application }
    enum Voice: String, CaseIterable, Codable { case ask, here, mac, skydive, developer }
    enum Skydive: String, Codable { case mac, here }
    enum Shortcut: String, CaseIterable, Codable {
        case unset, controlSpace, optionSpace, commandShiftSpace, doubleControl, doubleRightCommand

        var events: [RemoteInput] {
            switch self {
            case .unset: []
            case .controlSpace: RemoteInput.chord(44, modifiers: [224])
            case .optionSpace: RemoteInput.chord(44, modifiers: [226])
            case .commandShiftSpace: RemoteInput.chord(44, modifiers: [227, 225])
            case .doubleControl: RemoteInput.chord(224) + RemoteInput.chord(224)
            case .doubleRightCommand: RemoteInput.chord(231) + RemoteInput.chord(231)
            }
        }
    }

    var touch = Touch.direct
    var directWithPointer = false
    var holdForSecondary = true
    var trackingSpeed = 1.0
    var scrollingSpeed = 1.0
    var naturalScrolling = true
    var pinch = Pinch.picture
    var keyboardForText = false
    var showEscape = true
    var fillWindows = false
    var externalDisplay = false
    var skydiveInput = Skydive.mac
    var voice = Voice.ask
    var dictationShortcut = Shortcut.unset
    var skydiveShortcut = Shortcut.unset

    static let speedRange = 0.25...2.5
    var valid: Bool { Self.speedRange.contains(trackingSpeed) && Self.speedRange.contains(scrollingSpeed) }

    func touchMode(pointerConnected: Bool, external: Bool) -> Touch {
        if external { return .trackpad }
        return directWithPointer && pointerConnected ? .direct : touch
    }

    func wheel(_ delta: CGFloat) -> RemoteInput? {
        guard delta.isFinite, valid else { return nil }
        let amount = delta * scrollingSpeed * (naturalScrolling ? 1 : -1)
        let pixels = Int(max(-1200, min(1200, amount.rounded())))
        return pixels == 0 ? nil : RemoteInput(kind: .wheel, code: pixels)
    }
}

extension RemoteInput {
    static func chord(_ key: Int, modifiers: [Int] = []) -> [RemoteInput] {
        let keys = modifiers + [key]
        return keys.map { RemoteInput(kind: .keyDown, code: $0) }
            + keys.reversed().map { RemoteInput(kind: .keyUp, code: $0) }
    }
}

// View coordinates are fractions of the visible surface. The pointer stays in desktop coordinates.
struct PictureTransform: Equatable {
    private(set) var scale: CGFloat = 1
    private(set) var offset = CGPoint.zero
    private(set) var coverage = CGSize(width: 1, height: 1)

    var magnification: CGSize { CGSize(width: coverage.width * scale, height: coverage.height * scale) }
    var canPan: Bool { magnification.width > 1 || magnification.height > 1 }

    func fitting(_ coverage: CGSize) -> Self {
        guard self.coverage != coverage, coverage.width.isFinite, coverage.height.isFinite,
              coverage.width >= 1, coverage.height >= 1 else { return self }
        var value = self
        value.coverage = coverage
        value.offset = CGPoint(x: offset.x * coverage.width / self.coverage.width,
                               y: offset.y * coverage.height / self.coverage.height)
        value.pan(by: .zero)
        return value
    }

    func imagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(1, max(0, (point.x - 0.5 - offset.x) / magnification.width + 0.5)),
                y: min(1, max(0, (point.y - 0.5 - offset.y) / magnification.height + 0.5)))
    }

    func viewPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - 0.5) * magnification.width + 0.5 + offset.x,
                y: (point.y - 0.5) * magnification.height + 0.5 + offset.y)
    }

    mutating func zoom(by factor: CGFloat, at anchor: CGPoint) {
        guard factor.isFinite, factor > 0, anchor.x.isFinite, anchor.y.isFinite else { return }
        let image = imagePoint(anchor)
        scale = min(5, max(1, scale * factor))
        let current = viewPoint(image)
        pan(by: CGPoint(x: anchor.x - current.x, y: anchor.y - current.y))
    }

    mutating func pan(by delta: CGPoint) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        let dx = (magnification.width - 1) / 2, dy = (magnification.height - 1) / 2
        offset.x = min(dx, max(-dx, offset.x + delta.x))
        offset.y = min(dy, max(-dy, offset.y + delta.y))
    }

    mutating func center(on point: CGPoint) {
        let target = viewPoint(point)
        pan(by: CGPoint(x: 0.5 - target.x, y: 0.5 - target.y))
    }

    mutating func reveal(_ cursor: CGPoint) {
        guard canPan else { return }
        let point = viewPoint(cursor)
        pan(by: CGPoint(x: min(0.98, max(0.02, point.x)) - point.x,
                        y: min(0.98, max(0.02, point.y)) - point.y))
    }
}

struct RemotePointer {
    var point = CGPoint(x: 0.5, y: 0.5)

    mutating func move(by delta: CGPoint, speed: Double, zoom: CGSize) {
        guard ControlPreferences.speedRange.contains(speed), zoom.width >= 1, zoom.height >= 1,
              delta.x.isFinite, delta.y.isFinite else { return }
        point.x = min(1, max(0, point.x + delta.x * speed / zoom.width))
        point.y = min(1, max(0, point.y + delta.y * speed / zoom.height))
    }
}
