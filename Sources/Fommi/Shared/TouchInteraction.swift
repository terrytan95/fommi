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
    private let canScroll: Bool
    private(set) var pointer: RemotePointer
    private(set) var picture: PictureTransform
    private var phase = Phase.tap
    private var primary: Int
    private var start: CGPoint
    private var previous: CGPoint
    private var tapFingers: [Finger] = []
    private var separation: CGFloat = 0
    private var zoomRemainder: CGFloat = 1
    private var scrollRemainder: CGFloat = 0
    private var scrollTarget: CGPoint?
    private var began: ContinuousClock.Instant

    init(first: Finger, size: CGSize, controls: ControlPreferences, mode: ControlPreferences.Touch,
         windows: Bool, pointer: RemotePointer, picture: PictureTransform, canScroll: Bool = true,
         now: ContinuousClock.Instant = .now) {
        primary = first.id
        start = first.position
        previous = first.position
        self.size = size
        self.controls = controls
        self.mode = mode
        self.windows = windows
        self.canScroll = canScroll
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
        return [event(.down, button)]
    }

    mutating func update(_ touches: [Finger], ended: [Finger] = [], now: ContinuousClock.Instant = .now) -> [RemoteInput] {
        // UIKit can deliver the last movement with the lift, including during a handoff.
        guard !ended.isEmpty else { return sample(touches, now: now) }
        return sample(touches + ended, now: now) + sample(touches, now: now)
    }

    private mutating func sample(_ touches: [Finger], now: ContinuousClock.Instant) -> [RemoteInput] {
        if touches.isEmpty {
            defer { phase = .cancelled }
            switch phase {
            case .tap:
                guard target(start) else { return [] }
                return [event(.down, 0), event(.up, 0)]
            case .holding(let button): return [event(.up, button)]
            case .two, .draining:
                guard !tapFingers.isEmpty, now - began <= .milliseconds(450) else { return [] }
                guard target(start) else { return [] }
                return [event(.down, 1), event(.up, 1)]
            default: return []
            }
        }

        if case .holding = phase {
            guard let finger = touches.first(where: { $0.id == primary }) else {
                primary = touches[0].id
                previous = dragPoint(touches[0].position)
                return []
            }
            return move(to: finger.position)
        }
        guard touches.count <= 2 else { phase = .cancelled; return [] }
        if case .cancelled = phase { return [] }
        if phase == .two || phase == .draining {
            for finger in touches {
                guard let origin = tapFingers.first(where: { $0.id == finger.id })?.position,
                      hypot(finger.position.x - origin.x, finger.position.y - origin.y) < 6 else {
                    tapFingers = []
                    break
                }
            }
            if phase == .draining {
                if touches.count != 1 { phase = .cancelled }
                return []
            }
        }
        if touches.count == 2 {
            let a = touches[0].position, b = touches[1].position
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let distance = max(1, hypot(b.x - a.x, b.y - a.y))
            switch phase {
            case .tap, .moving:
                if phase == .tap { tapFingers = touches }
                phase = .two
                start = middle
                previous = middle
                separation = distance
                return []
            case .two, .pan, .scroll:
                let drift = hypot(middle.x - start.x, middle.y - start.y)
                let change = abs(distance - separation)
                if change >= 6, change > drift, phase == .two || controls.pinch == .picture {
                    phase = .pinch
                } else if drift >= 6 {
                    if phase == .two {
                        let horizontal = abs(middle.x - start.x) >= abs(middle.y - start.y)
                        if !canScroll || (horizontal && picture.magnification.width > 1) {
                            phase = .pan
                        } else {
                            phase = .scroll
                            if mode == .direct { scrollTarget = picture.imagePoint(unit(start)) }
                        }
                    }
                    // Measure a later pinch from the last intentional translation.
                    start = middle
                    separation = distance
                } else if phase == .two { return [] }
            default: break
            }
            let delta = CGPoint(x: middle.x - previous.x, y: middle.y - previous.y)
            defer { previous = middle }
            if case .pinch = phase {
                defer { separation = distance }
                if controls.pinch == .application {
                    return pinch(by: distance / separation, at: middle, physical: false)
                }
                picture.zoom(by: distance / separation, at: unit(previous))
            }
            if phase == .pan || phase == .pinch {
                picture.pan(by: unit(delta))
                return []
            }
            guard delta.y != 0 else { return [] }
            scrollRemainder += delta.y
            guard let wheel = controls.wheel(scrollRemainder), let pixels = wheel.code else { return [] }
            scrollRemainder -= CGFloat(pixels) / controls.scrollingSpeed * (controls.naturalScrolling ? 1 : -1)
            // Older hosts scroll under the pointer. New hosts can target the first wheel immediately.
            if let scrollTarget {
                self.scrollTarget = nil
                pointer.point = scrollTarget
                return [event(.move), event(.wheel, pixels)]
            }
            return [mode == .direct ? event(.wheel, pixels) : wheel]
        }

        let position = touches[0].position
        switch phase {
        case .two: phase = .draining
        case .pan, .scroll, .pinch: phase = .cancelled
        case .tap:
            guard hypot(position.x - start.x, position.y - start.y) >= 5 else {
                previous = dragPoint(position)
                return []
            }
            previous = start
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

    private func dragPoint(_ point: CGPoint) -> CGPoint {
        guard mode == .direct else { return point }
        return CGPoint(x: min(size.width, max(0, point.x)), y: min(size.height, max(0, point.y)))
    }

    private mutating func move(to point: CGPoint) -> [RemoteInput] {
        let position = dragPoint(point)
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
