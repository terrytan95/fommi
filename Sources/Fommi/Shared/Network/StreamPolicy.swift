import Foundation

struct CursorPosition: Codable, Equatable, Sendable {
    let x, y: Double
    var valid: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

extension Duration {
    var streamMS: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}

struct StreamReport {
    let mbps: Double
    let encodeMS: Double?
    let decodeMS: Double
    let roundTripMS: Double?
    let jitterMS: Double?
    var usedDatagrams = false
    var summary: String {
        var parts = [usedDatagrams ? "QUIC + TCP" : "TCP", String(format: "%.2f Mbps", mbps)]
        if let roundTripMS { parts.append(String(format: "RTT %.1f ms", roundTripMS)) }
        if let jitterMS { parts.append(String(format: L("Jitter %.1f ms"), jitterMS)) }
        if let encodeMS { parts.append(String(format: L("Encode %.1f ms"), encodeMS)) }
        parts.append(String(format: L("Decode %.1f ms"), decodeMS))
        return parts.joined(separator: " · ")
    }
}

struct StreamPolicy {
    private(set) var percent = 100
    private(set) var depth = 2
    private var slow = 0
    private var fast = 0
    private var previousRTT: Double?
    private var jitter: Double?
    var receivedDatagram = false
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
    }

    mutating func observe(fps: Double, target: Int, continuous: Bool) {
        guard continuous, target > 0, fps.isFinite else { slow = 0; fast = 0; return }
        let ratio = fps / Double(target)
        let needed = min(5, max(2, 1 + Int(ceil((previousRTT ?? 0) * Double(target) / 1000))))
        if depth > needed { depth -= 1 }
        if ratio < 0.9 && depth < needed { depth += 1; slow = 0; fast = 0; return }
        slow = ratio < 0.75 ? slow + 1 : 0
        fast = ratio >= 0.92 ? fast + 1 : 0
        if slow >= 2 { percent = max(35, percent * 4 / 5); slow = 0 }
        if fast >= 6 { percent = min(100, percent + 10); fast = 0 }
    }

    mutating func record(bytes size: Int, encodeMS: Double?, decodeMS: Double,
                         now: ContinuousClock.Instant = .now) -> StreamReport? {
        guard let start else { self.start = now; return nil }
        count += 1
        bytes += size
        decode += decodeMS
        if let encodeMS { encode += encodeMS; encoded += 1 }
        let elapsed = (now - start).streamMS
        guard elapsed >= 1000 else { return nil }
        defer { receivedDatagram = false; self.start = now; bytes = 0; count = 0; encode = 0; decode = 0; encoded = 0 }
        return StreamReport(mbps: Double(bytes) * 0.008 / elapsed,
                            encodeMS: encoded > 0 ? encode / Double(encoded) : nil,
                            decodeMS: decode / Double(count), roundTripMS: previousRTT, jitterMS: jitter, usedDatagrams: receivedDatagram)
    }
}
