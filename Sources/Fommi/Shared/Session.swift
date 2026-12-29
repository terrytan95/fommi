import CoreGraphics
import Foundation
import Observation

struct StreamKey: Equatable {
    let attempt: UUID
    let scope = UUID()
}

struct Viewport: Equatable {
    let bounds: CGRect
    let pixels: CGSize

    init(size: CGSize, pixels: CGSize) {
        self.pixels = pixels
        guard pixels.width > 0, pixels.height > 0, size.width > 0, size.height > 0 else {
            bounds = .zero
            return
        }
        let scale = min(size.width / pixels.width, size.height / pixels.height)
        let width = pixels.width * scale, height = pixels.height * scale
        bounds = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                        width: width, height: height)
    }

    func pixel(at point: CGPoint) -> CGPoint? {
        guard !bounds.isEmpty, bounds.contains(point) else { return nil }
        return CGPoint(x: floor((point.x - bounds.minX) * pixels.width / bounds.width),
                       y: floor((point.y - bounds.minY) * pixels.height / bounds.height))
    }
}

enum Phase: Equatable {
    case idle, connecting, waiting, connected, paused, revoked, reconnecting, disconnecting, failed
}

enum Problem: Equatable {
    case engineMissing, chooseController, pairFirst, unreachable, ended, cancelled, lost, rendering
}

// Only the transport may produce decoded frames in a real session. Fixtures have no live signal.
struct MediaBuffer {
    let demo: Bool
    private(set) var frame: CGImage?
    private var evidence: ContinuousClock.Instant?

    init(demo: Bool) { self.demo = demo }

    mutating func receive(_ image: CGImage, at now: ContinuousClock.Instant) {
        frame = image
        if !demo { evidence = now }
    }

    mutating func confirmCurrent(at now: ContinuousClock.Instant) {
        if !demo && frame != nil { evidence = now }
    }

    func current(at now: ContinuousClock.Instant) -> CGImage? {
        if demo { return frame }
        guard let evidence, evidence <= now, now - evidence < .seconds(3) else { return nil }
        return frame
    }

    mutating func clear() { frame = nil; evidence = nil }
}

@MainActor @Observable
final class Session {
    private(set) var phase = Phase.idle
    private(set) var target: UUID?
    private(set) var key: StreamKey?
    private(set) var established = false
    private(set) var media: MediaBuffer
    private(set) var canControl = false
    private(set) var problem: Problem?
    private(set) var picture = PictureState(target: Picture(), capabilities: .unknown)
    private(set) var previewVisible = false
    private(set) var held = Set<Int>()
    private(set) var focused = false

    var pending: UUID? { established ? nil : target }
    var preview: CGImage? { previewVisible && phase == .connected ? media.current(at: .now) : nil }
    var live: Bool { !media.demo && preview != nil }

    init(demo: Bool) { media = MediaBuffer(demo: demo) }

    func begin(_ id: UUID, preferences: Picture) -> StreamKey? {
        guard target == nil else { return nil }
        target = id
        phase = .connecting
        problem = nil
        key = StreamKey(attempt: UUID())
        picture = PictureState(target: preferences, capabilities: media.demo ? .demo : .unknown)
        return key
    }

    func waitForApproval(_ token: StreamKey) {
        if token == key && phase == .connecting { phase = .waiting }
    }

    // A true return value identifies exactly one history write, even after a reconnect.
    func receive(_ image: CGImage, token: StreamKey, identityVerified: Bool,
                 inputAllowed: Bool, at now: ContinuousClock.Instant = .now) -> Bool {
        guard token == key, identityVerified, target != nil,
              [.connecting, .waiting, .reconnecting, .connected].contains(phase) else { return false }
        let first = !established
        established = true
        phase = .connected
        media.receive(image, at: now)
        canControl = inputAllowed && !media.demo
        if !canControl { blur() }
        return first
    }

    func confirmMedia(_ token: StreamKey, at now: ContinuousClock.Instant) {
        if token == key && phase == .connected { media.confirmCurrent(at: now) }
    }

    func invalidate(_ token: StreamKey, reason: Phase) {
        guard token == key, established, [.reconnecting, .paused, .revoked].contains(reason) else { return }
        blur()
        canControl = false
        media.clear()
        picture.cancel()
        picture.measure(fps: nil)
        key = StreamKey(attempt: token.attempt)
        phase = reason
    }

    func changePicture(_ value: Picture, for token: StreamKey) -> UUID? {
        guard key == token, phase == .connected else { return nil }
        return picture.request(value)
    }

    func resolvePicture(_ id: UUID, for token: StreamKey, result: Picture?) {
        guard key == token, phase == .connected else { return }
        picture.resolve(id, applied: result)
    }

    func showPreview(_ visible: Bool) {
        previewVisible = visible
        if visible { blur() }
    }

    func focus() {
        focused = phase == .connected && canControl && !previewVisible && media.current(at: .now) != nil
    }

    func press(_ code: Int) {
        guard focused, canControl, media.current(at: .now) != nil else { blur(); return }
        held.insert(code)
    }

    func release(_ code: Int) { held.remove(code) }
    func blur() { focused = false; held.removeAll() }

    func finish(_ token: StreamKey?, reason: Problem? = nil) {
        guard token == key else { return }
        phase = .disconnecting
        blur()
        canControl = false
        key = nil
        established = false
        target = nil
        media.clear()
        picture = PictureState(target: Picture(), capabilities: .unknown)
        problem = reason
        phase = (reason == nil || reason == .ended || reason == .cancelled) ? .idle : .failed
    }
}
