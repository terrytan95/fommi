import Foundation

struct CursorPosition: Codable, Equatable, Sendable {
    let x, y: Double
    var valid: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

extension Duration {
    var streamMS: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}

// Only negotiated relay video can restart. Count gaps once, not their queued dependents.
struct RelayRecovery {
    private(set) var retryAt: ContinuousClock.Instant?
    private(set) var retries = 0
    private var lastLoss: ContinuousClock.Instant?
    private(set) var exhausted = false

    mutating func lost(laneReady: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        defer { lastLoss = now }
        if laneReady && lastLoss.map({ now - $0 > .seconds(5) }) != false { return true }
        if retries < 2 { retryAt = now + .seconds(retries == 0 ? 3 : 8) }
        else { exhausted = true }
        return false
    }

    mutating func resume(now: ContinuousClock.Instant = .now) -> Bool {
        guard let retryAt, now >= retryAt else { return false }
        self.retryAt = nil
        retries += 1
        return true
    }
}

struct StreamReport {
    let mbps: Double
    let encodeMS: Double?
    let decodeMS: Double
    let roundTripMS: Double?
    let jitterMS: Double?
    var usedDatagrams = false
    var embedded = false
    var lostFrames = 0
    var recovered = 0
    var quicPercent = 0.0
    var decodedFPS = 0.0
    var shownFPS: Double?
    var presentMS: Double?
    var pathNote: String?
}

enum TransportMode: String, CaseIterable {
    case auto, quic, tcp

    var title: String {
        switch self {
        case .auto: L("Auto")
        case .quic: L("Prefer QUIC (UDP)")
        case .tcp: L("TCP only")
        }
    }
}

struct StreamPolicy {
    private var congested = false
    private var unstable = 0
    private var stable = 0
    private var queueHold = 0

    func useDatagrams(_ mode: TransportMode) -> Bool {
        mode == .quic || (mode == .auto && !congested)
    }

    func fragments(maximum: Int, fps: Int, relay: Bool) -> Int {
        let ceiling = relay ? (fps > 60 ? 32 : 48) : 96
        let limit = burstLimit
        return min(maximum, limit == 32 ? ceiling : limit)
    }
    private(set) var percent = 100
    private(set) var depth = 2
    private var lastEncodeMS: Double?
    private var slow = 0
    private var fast = 0
    private var previousRTT: Double?
    private var jitter: Double?
    private var quic = 0
    private var shown = 0
    private var presentation = 0.0
    private var pressure = 0
    private(set) var autoRate = Picture.Rate.sixty
    var recovered = 0

    var burstLimit: Int {
        if pressure > 0 || (jitter ?? 0) > 10 { return 16 }
        return (previousRTT ?? 0) > 50 || (jitter ?? 0) > 4 ? 24 : 32
    }

    mutating func lost() {
        lostFrames += 1
        pressure = 4
        depth = min(depth, 2)
        queueHold = 4
        fast = 0
        percent = max(35, percent * 4 / 5)
    }

    mutating func presented(_ ms: Double) {
        guard ms.isFinite, (0...3000).contains(ms) else { return }
        presentation += ms
        shown += 1
    }

    func target(_ requested: Picture, automatic: Bool, choices: PictureCapabilities) -> Picture {
        guard automatic, requested.rate == .sixty, autoRate != .sixty else { return requested }
        var adjusted = requested
        adjusted.rate = autoRate
        return choices.supports(adjusted) ? adjusted : requested
    }
    var lostFrames = 0
    var embedded = false
    private var bytes = 0
    private var count = 0
    private var encode = 0.0
    private var encoded = 0
    private var decode = 0.0
    private var start: ContinuousClock.Instant?

    mutating func echo(_ ms: Double) {
        guard ms.isFinite, (0...3000).contains(ms) else { return }
        if let previousRTT {
            let delta = abs(ms - previousRTT)
            jitter = jitter.map { $0 * 0.75 + delta * 0.25 } ?? delta
        }
        previousRTT = ms
        // Avoid switching paths on an isolated timing spike.
        if ms > 180 || (jitter ?? 0) > 30 {
            unstable = min(2, unstable + 1)
            stable = 0
            if unstable == 2 { congested = true }
        } else {
            unstable = 0
            stable = ms < 140 && (jitter ?? 0) < 15 ? min(3, stable + 1) : 0
            if stable == 3 { congested = false }
        }
    }

    mutating func observe(fps: Double, target: Int, continuous: Bool) {
        guard continuous, target > 0, fps.isFinite else { slow = 0; fast = 0; return }
        let ratio = fps / Double(target)
        let interval = 1000 / Double(target)
        let headroom = (previousRTT ?? 3000) + (jitter ?? 0) * 2 + (lastEncodeMS ?? 3000)
        // Drain stale pulls quickly. Probe a single outstanding frame only on a healthy path.
        if queueHold > 0 { queueHold -= 1 }
        if depth == 1 && (ratio < 0.92 || headroom >= interval) { depth = 2; queueHold = 5 }
        let shallow = queueHold == 0 && headroom < interval * 0.8 && ratio >= 0.95
        let needed = shallow ? 1 : min(5, max(2, 1 + Int(ceil((previousRTT ?? 0) / interval))))
        if depth > needed, needed > 1 || fast >= 1 { depth = needed }
        if ratio < 0.9 && depth < needed { depth += 1; slow = 0; fast = 0; return }
        slow = ratio < 0.75 ? slow + 1 : 0
        fast = ratio >= 0.92 ? fast + 1 : 0
        if slow >= 2 {
            percent = max(35, percent * 4 / 5)
            if percent <= 55 { autoRate = autoRate == .sixty ? .fortyFive : .thirty }
            slow = 0
        }
        if fast >= 6 {
            percent = min(100, percent + 10)
            if percent >= 65 { autoRate = autoRate == .thirty ? .fortyFive : .sixty }
            fast = 0
        }
    }

    mutating func record(bytes size: Int, encodeMS: Double?, decodeMS: Double,
                         datagram: Bool = false, now: ContinuousClock.Instant = .now) -> StreamReport? {
        guard let start else { self.start = now; return nil }
        count += 1
        if datagram { quic += 1 }
        bytes += size
        decode += decodeMS
        if let encodeMS { encode += encodeMS; encoded += 1 }
        let elapsed = (now - start).streamMS
        guard elapsed >= 1000 else { return nil }
        lastEncodeMS = encoded > 0 ? encode / Double(encoded) : nil
        defer {
            pressure = max(0, pressure - 1)
            quic = 0; shown = 0; presentation = 0
            self.start = now; bytes = 0; count = 0; encode = 0; decode = 0; encoded = 0
        }
        return StreamReport(mbps: Double(bytes) * 0.008 / elapsed,
                            encodeMS: lastEncodeMS,
                            decodeMS: decode / Double(count), roundTripMS: previousRTT, jitterMS: jitter,
                            usedDatagrams: quic > 0, embedded: embedded, lostFrames: lostFrames,
                            recovered: recovered, quicPercent: Double(quic) * 100 / Double(count),
                            decodedFPS: Double(count) * 1000 / elapsed,
                            shownFPS: shown == 0 ? nil : Double(shown) * 1000 / elapsed,
                            presentMS: shown == 0 ? nil : presentation / Double(shown))
    }
}

enum StreamQuality: String, CaseIterable, Codable, Sendable {
    case responsive, balanced, detail, economy

    var title: String {
        switch self {
        case .responsive: L("Low latency")
        case .balanced: L("Balanced")
        case .detail: L("Fine detail")
        case .economy: L("Data saver")
        }
    }

    func budget(_ adaptive: Int) -> Int {
        switch self {
        case .responsive: max(35, adaptive * 7 / 10)
        case .balanced: adaptive
        case .detail: min(150, adaptive * 3 / 2)
        case .economy: max(35, adaptive / 2)
        }
    }

    var maxAutoTier: Int {
        switch self {
        case .economy: 1
        case .responsive: 2
        default: MobilePictureTarget.topTier
        }
    }
}
