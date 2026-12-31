import CoreGraphics
import Foundation
import Observation

struct StreamKey: Equatable {
    let attempt: UUID
    let scope = UUID()
}

// In-memory only. Neither a grant nor a route survives an interruption.
struct SessionRecovery {
    let target: UUID
    let host: Fingerprint
    let controller: Fingerprint
    let port: UInt16
    var transform: PictureTransform
}

struct Viewport: Equatable {
    let bounds: CGRect
    let pixels: CGSize

    let coverage: CGSize

    init(size: CGSize, pixels: CGSize, fill: Bool = false) {
        self.pixels = pixels
        guard pixels.width > 0, pixels.height > 0, size.width > 0, size.height > 0,
              pixels.width.isFinite, pixels.height.isFinite, size.width.isFinite, size.height.isFinite else {
            coverage = CGSize(width: 1, height: 1)
            bounds = .zero
            return
        }
        if fill {
            let ratio = (pixels.width / pixels.height) / (size.width / size.height)
            coverage = CGSize(width: max(1, ratio), height: max(1, 1 / ratio))
            bounds = CGRect(origin: .zero, size: size)
            return
        }
        coverage = CGSize(width: 1, height: 1)
        let scale = min(size.width / pixels.width, size.height / pixels.height)
        let width = pixels.width * scale, height = pixels.height * scale
        bounds = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2,
                        width: width, height: height)
    }

    // The input surface excludes bars. PictureTransform maps any crop back to the desktop.
    static func normalized(_ point: CGPoint, in bounds: CGRect, dragging: Bool = false) -> CGPoint? {
        guard !bounds.isEmpty, point.x.isFinite, point.y.isFinite, dragging || bounds.contains(point) else { return nil }
        return CGPoint(x: max(0, min(1, (point.x - bounds.minX) / max(1, bounds.width - 1))),
                       y: max(0, min(1, (point.y - bounds.minY) / max(1, bounds.height - 1))))
    }

    func pixel(at point: CGPoint) -> CGPoint? {
        guard !bounds.isEmpty, bounds.contains(point) else { return nil }
        let unit = CGPoint(x: (point.x - bounds.minX) / bounds.width,
                           y: (point.y - bounds.minY) / bounds.height)
        let mapped = PictureTransform().fitting(coverage).imagePoint(unit)
        return CGPoint(x: min(pixels.width - 1, floor(mapped.x * pixels.width)),
                       y: min(pixels.height - 1, floor(mapped.y * pixels.height)))
    }
}

enum Phase: Equatable {
    case idle, connecting, waiting, connected, paused, revoked, reconnecting, disconnecting, failed
}

enum Problem: Error, Equatable {
    case chooseController, pairFirst, unreachable, ended, cancelled, lost, rendering
    case identity, secureStore, changedPeer, duplicatePeer, refused, incompatible, capture
    case timeout, busy, localNetwork, cannotListen, pictureUnsupported, sameDevice
    case accountUnavailable, multipleInvitations, accountTimeout, cableSimulator
    case nameResolution, portClosed, noRoute, invalidCode, noLocalAddress, fullAddressList
}

// Only the transport may produce decoded frames in a real session. Fixtures have no live signal.
struct MediaBuffer {
    let demo: Bool
    private(set) var display: DisplayFrame?
    var frame: CGImage? { display?.image }
    private(set) var evidence: ContinuousClock.Instant?

    init(demo: Bool) { self.demo = demo }

    mutating func receive(_ image: CGImage, at now: ContinuousClock.Instant) {
        receive(DisplayFrame(image), at: now)
    }

    mutating func receive(_ image: DisplayFrame, at now: ContinuousClock.Instant) {
        display = image
        if !demo { evidence = now }
    }

    mutating func confirmCurrent(at now: ContinuousClock.Instant) {
        if !demo && display != nil { evidence = now }
    }

    func current(at now: ContinuousClock.Instant) -> CGImage? {
        currentDisplay(at: now)?.image
    }

    func currentDisplay(at now: ContinuousClock.Instant) -> DisplayFrame? {
        if demo { return display }
        guard let evidence, evidence <= now, now - evidence < .seconds(3) else { return nil }
        return display
    }

    mutating func clear() { display = nil; evidence = nil }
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
    var recovery: SessionRecovery?
    private(set) var problemTarget: UUID?
    private(set) var picture = PictureState(target: Picture(), capabilities: .unknown)
    private(set) var previewVisible = false
    private(set) var held = Set<Int>()
    private(set) var focused = false
    private(set) var focusOwner: ObjectIdentifier?
    var transform = PictureTransform()
    private(set) var receivedSize: CGSize?
    private(set) var receivedVideo: Packet.Video?
    private(set) var frameAspect: CGFloat = 16.0 / 9
    @ObservationIgnored var viewportPixels: CGSize?
    var pointer = RemotePointer()
    var remoteCursor: CursorPosition?
    #if os(macOS)
    // The Mac controller already has a native pointer. Viewers still need the host pointer.
    var canvasCursor: CursorPosition? { canControl ? nil : remoteCursor }
    #endif
    private(set) var recentFPS: [Double] = []
    var measurements: StreamReport? {
        didSet {
            guard let measurements else { recentFPS.removeAll(); return }
            recentFPS.append(measurements.decodedFPS)
            if recentFPS.count > 60 { recentFPS.removeFirst() }
        }
    }
    var supportsQuality = false
    enum AudioState: Equatable {
        case unavailable, off, waiting(UUID), receiving(UUID), stopped
        var id: UUID? {
            switch self {
            case .waiting(let id), .receiving(let id): id
            default: nil
            }
        }
    }
    var audio = AudioState.unavailable {
        didSet { if oldValue.id != audio.id { audioPlayer.stop() } }
    }
    @ObservationIgnored var audioPlayer = SystemAudioPlayer()
    var acceptsClipboard = false
    var sharesClipboard = false
    enum ClipboardRead {
        case idle, waiting(UUID, ContinuousClock.Instant, @MainActor (String) -> Bool), copied, unavailable

        var id: UUID? {
            if case .waiting(let id, _, _) = self { return id }
            return nil
        }
    }
    var clipboardRead = ClipboardRead.idle
    var files: FileTransfer?
    enum ClipboardState { case idle, sending, sent, disabled, retry, invalid }
    var clipboardState = ClipboardState.idle
    @ObservationIgnored var nextClipboardWrite: ContinuousClock.Instant?
    private(set) var editingText = false

    func updateTextFocus(_ active: Bool, token: StreamKey) {
        guard key == token, phase == .connected else { return }
        if editingText != (active && canControl) { editingText = active && canControl }
    }

    func stopTransfers() {
        audio = .unavailable
        acceptsClipboard = false
        sharesClipboard = false
        clipboardRead = .idle
        files?.stop()
        files = nil
        clipboardState = .idle
        nextClipboardWrite = nil
    }

    private func clearInteraction() {
        transform = PictureTransform()
        receivedSize = nil
        receivedVideo = nil
        remoteCursor = nil
        measurements = nil
        supportsQuality = false
        stopTransfers()
        viewportPixels = nil
        frameAspect = 16.0 / 9
        pointer = RemotePointer()
        editingText = false
    }

    @ObservationIgnored var onBlur: (() -> Void)?
    private var thumbnail: CGImage?
    private var lastPreview: ContinuousClock.Instant?
    private var previewEvidence: ContinuousClock.Instant?

    var pending: UUID? { established ? nil : target }
    var preview: CGImage? {
        guard previewVisible, phase == .connected, let thumbnail else { return nil }
        if let previewEvidence {
            let now = ContinuousClock.now
            guard previewEvidence <= now, now - previewEvidence < .seconds(3) else { return nil }
        }
        return thumbnail
    }
    var live: Bool { !media.demo && preview != nil }

    init(demo: Bool) { media = MediaBuffer(demo: demo) }

    func begin(_ id: UUID, preferences: Picture) -> StreamKey? {
        guard target == nil else { return nil }
        recovery = nil
        target = id
        phase = .connecting
        problem = nil
        problemTarget = nil
        key = StreamKey(attempt: UUID())
        picture = PictureState(target: preferences, capabilities: media.demo ? .demo : .unknown)
        return key
    }

    func waitForApproval(_ token: StreamKey) {
        if token == key && phase == .connecting { phase = .waiting }
    }

    // A true return value identifies exactly one history write, even after a reconnect.
    func receive(_ image: CGImage, token: StreamKey, identityVerified: Bool,
                 inputAllowed: Bool, video: Packet.Video? = nil, at now: ContinuousClock.Instant = .now) -> Bool {
        receive(DisplayFrame(image), token: token, identityVerified: identityVerified,
                inputAllowed: inputAllowed, video: video, at: now)
    }

    func receive(_ image: DisplayFrame, token: StreamKey, identityVerified: Bool,
                 inputAllowed: Bool, video: Packet.Video?, at now: ContinuousClock.Instant = .now) -> Bool {
        guard token == key, identityVerified, target != nil,
              [.connecting, .waiting, .reconnecting, .connected].contains(phase) else { return false }
        let first = !established
        if first { established = true }
        if phase != .connected { phase = .connected }
        let size = CGSize(width: image.width, height: image.height)
        if receivedSize != size { receivedSize = size }
        let aspect = size.width / size.height
        if abs(aspect - frameAspect) > 0.001 { frameAspect = aspect }
        if !media.demo && receivedVideo != video { receivedVideo = video }
        media.receive(image, at: now)
        if previewVisible, media.demo || lastPreview.map({ now - $0 >= .milliseconds(200) }) ?? true {
            thumbnail = image.image
            lastPreview = now
            previewEvidence = media.evidence
        }
        if canControl != (inputAllowed && !media.demo) {
            canControl = inputAllowed && !media.demo
            if !canControl { editingText = false; blur() }
        }
        return first
    }

    func confirmMedia(_ token: StreamKey, at now: ContinuousClock.Instant) {
        if token == key && phase == .connected {
            media.confirmCurrent(at: now)
            if thumbnail != nil { previewEvidence = media.evidence }
        }
    }

    func invalidate(_ token: StreamKey, reason: Phase) {
        guard token == key, established, [.reconnecting, .paused, .revoked].contains(reason) else { return }
        blur()
        canControl = false
        thumbnail = nil
        lastPreview = nil
        previewEvidence = nil
        clearInteraction()
        media.clear()
        picture.cancel()
        picture.measure(fps: nil)
        key = StreamKey(attempt: token.attempt)
        phase = reason
    }

    func negotiate(_ capabilities: PictureCapabilities, token: StreamKey) -> Bool {
        guard key == token, !media.demo, phase != .connected,
              capabilities.supports(picture.requested) else { return false }
        picture = PictureState(target: picture.requested, capabilities: capabilities)
        return picture.request(picture.requested) != nil
    }

    @ObservationIgnored private var lastFPSUpdate: ContinuousClock.Instant?

    func measure(_ fps: Double, token: StreamKey, at now: ContinuousClock.Instant = .now) {
        guard key == token, phase == .connected else { return }
        // Limit the readout only. Adaptive streaming still consumes every sample.
        if picture.measuredFPS != nil, let lastFPSUpdate, now - lastFPSUpdate < .seconds(10) { return }
        picture.measure(fps: fps)
        lastFPSUpdate = now
    }

    func updateAutomatic(_ value: Picture, for token: StreamKey) {
        guard key == token, phase == .connected else { return }
        picture.updateAutomatic(value)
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
        thumbnail = visible && phase == .connected ? media.current(at: .now) : nil
        lastPreview = thumbnail == nil ? nil : .now
        previewEvidence = thumbnail == nil ? nil : media.evidence
        if visible { blur() }
    }

    func focus(owner: ObjectIdentifier? = nil) {
        guard phase == .connected, canControl, !previewVisible, media.currentDisplay(at: .now) != nil else {
            blur()
            return
        }
        if focused && focusOwner != owner { blur() }
        focusOwner = owner
        focused = true
    }

    func press(_ code: Int) {
        guard focused, canControl, media.currentDisplay(at: .now) != nil else { blur(); return }
        held.insert(code)
    }

    func release(_ code: Int) { held.remove(code) }
    func blur(ifOwnedBy owner: ObjectIdentifier? = nil) {
        if let owner, owner != focusOwner { return }
        if clipboardRead.id != nil { clipboardRead = .idle }
        if focused || !held.isEmpty { onBlur?() }
        focusOwner = nil
        focused = false
        held.removeAll()
    }

    func finish(_ token: StreamKey?, reason: Problem? = nil) {
        guard token == key else { return }
        recovery = nil
        phase = .disconnecting
        blur()
        canControl = false
        key = nil
        established = false
        problemTarget = reason == nil ? nil : target
        target = nil
        thumbnail = nil
        lastPreview = nil
        previewEvidence = nil
        clearInteraction()
        media.clear()
        picture = PictureState(target: Picture(), capabilities: .unknown)
        problem = reason
        phase = (reason == nil || reason == .ended || reason == .cancelled) ? .idle : .failed
    }
}
