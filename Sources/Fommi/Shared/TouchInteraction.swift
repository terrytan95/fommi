import CoreGraphics
import Foundation

// One touch sequence owns at most one held button. A second finger can take over a drag.
struct TouchInteraction {
    struct Finger {
        let id: Int
        var position: CGPoint
    }
    private enum Phase: Equatable { case tap, moving, holding(Int), two, pan, scroll, pinch, draining, cancelled }
    let size: CGSize
    let controls: ControlPreferences
    let mode: ControlPreferences.Touch
    let windows: Bool
    private(set) var pointer: RemotePointer
    private(set) var picture: PictureTransform
    private var phase = Phase.tap
    private var primary: Int
    private var start: CGPoint
    private var previous: CGPoint
    private var separation: CGFloat = 0
    private var zoomRemainder: CGFloat = 1
    private var scrollRemainder: CGFloat = 0
    private var began: ContinuousClock.Instant

    init(first: Finger, size: CGSize, controls: ControlPreferences, mode: ControlPreferences.Touch,
         windows: Bool, pointer: RemotePointer, picture: PictureTransform, now: ContinuousClock.Instant = .now) {
        primary = first.id
        start = first.position
        previous = first.position
        self.size = size
        self.controls = controls
        self.mode = mode
        self.windows = windows
        self.pointer = pointer
        self.picture = picture
        self.began = now
    }

    private func unit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / max(1, size.width), y: point.y / max(1, size.height))
    }

    private mutating func target(_ point: CGPoint) -> Bool {
        if mode == .direct { pointer.point = picture.imagePoint(unit(point)); return true }
        let location = picture.viewPoint(pointer.point)
        guard (0...1).contains(location.x), (0...1).contains(location.y) else {
            picture.reveal(pointer.point)
            phase = .cancelled
            return false
        }
        return true
    }

    private func event(_ kind: RemoteInput.Kind, _ button: Int? = nil) -> RemoteInput {
        RemoteInput(kind: kind, x: pointer.point.x, y: pointer.point.y, code: button)
    }

    mutating func hold() -> [RemoteInput] {
        guard case .tap = phase else { return [] }
        let button = controls.holdForSecondary ? 1 : 0
        phase = .holding(button)
        guard target(start) else { return [] }
        previous = start
        return [event(.down, button)]
    }

    mutating func update(_ touches: [Finger], now: ContinuousClock.Instant = .now) -> [RemoteInput] {
        if touches.isEmpty {
            defer { phase = .cancelled }
            switch phase {
            case .tap:
                guard target(start) else { return [] }
                return [event(.down, 0), event(.up, 0)]
            case .holding(let button): return [event(.up, button)]
            case .two, .draining:
                guard now - began <= .milliseconds(450) else { return [] }
                guard target(start) else { return [] }
                return [event(.down, 1), event(.up, 1)]
            default: return []
            }
        }

        if case .holding = phase {
            guard let finger = touches.first(where: { $0.id == primary }) else {
                primary = touches[0].id
                previous = touches[0].position
                return []
            }
            return move(to: finger.position)
        }
        guard touches.count <= 2 else { phase = .cancelled; return [] }
        if case .cancelled = phase { return [] }
        if case .draining = phase { return [] }
        if touches.count == 2 {
            let a = touches[0].position, b = touches[1].position
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let distance = max(1, hypot(b.x - a.x, b.y - a.y))
            switch phase {
            case .tap, .moving:
                phase = .two
                start = middle
                previous = middle
                separation = distance
                return []
            case .two:
                let drift = hypot(middle.x - start.x, middle.y - start.y)
                let change = abs(distance - separation)
                guard max(drift, change) >= 6 else { return [] }
                let horizontal = abs(middle.x - start.x) >= abs(middle.y - start.y)
                let pan = picture.scale > 1 || (horizontal && picture.coverage.width > 1)
                phase = change > drift ? .pinch : pan ? .pan : .scroll
            default: break
            }
            let delta = CGPoint(x: middle.x - previous.x, y: middle.y - previous.y)
            defer { previous = middle }
            if controls.pinch == .picture {
                // Keep the initial span while scrolling so a gradual pinch can take over.
                if case .scroll = phase, abs(distance - separation) >= 6 { phase = .pinch }
                if phase == .pinch || phase == .pan {
                    picture.zoom(by: distance / separation, at: unit(previous))
                    picture.pan(by: unit(delta))
                    separation = distance
                    return []
                }
            }
            if case .pinch = phase {
                defer { separation = distance }
                return pinch(by: distance / separation, at: middle, physical: false)
            }
            if case .pan = phase {
                picture.pan(by: unit(delta))
                return []
            }
            scrollRemainder += delta.y
            guard let wheel = controls.wheel(scrollRemainder), let pixels = wheel.code else { return [] }
            scrollRemainder -= CGFloat(pixels) / controls.scrollingSpeed * (controls.naturalScrolling ? 1 : -1)
            return [wheel]
        }

        let position = touches[0].position
        switch phase {
        case .two: phase = .draining
        case .pan, .scroll, .pinch: phase = .cancelled
        case .tap:
            guard hypot(position.x - start.x, position.y - start.y) >= 5 else { return [] }
            if mode == .direct {
                phase = .holding(0)
                guard target(start) else { return [] }
                return [event(.down, 0)] + move(to: position)
            }
            phase = .moving
            return move(to: position)
        case .moving: return move(to: position)
        default: break
        }
        return []
    }

    private mutating func move(to position: CGPoint) -> [RemoteInput] {
        guard previous != position else { return [] }
        let delta = CGPoint(x: position.x - previous.x, y: position.y - previous.y)
        previous = position
        pointer.move(by: unit(delta), speed: mode == .direct ? 1 : controls.trackingSpeed, zoom: picture.magnification)
        picture.reveal(pointer.point)
        return [event(.move)]
    }

    mutating func pinch(by factor: CGFloat, at point: CGPoint, physical: Bool) -> [RemoteInput] {
        guard factor.isFinite, factor > 0 else { return [] }
        if !physical && controls.pinch == .picture {
            picture.zoom(by: factor, at: unit(point))
            return []
        }
        zoomRemainder *= factor
        guard zoomRemainder >= 1.16 || zoomRemainder <= 1 / 1.16 else { return [] }
        let zoomIn = zoomRemainder > 1
        zoomRemainder = 1
        return RemoteInput.chord(zoomIn ? 46 : 45, modifiers: [windows ? 224 : 227])
    }
}
