import Foundation

// Rotation never replenishes the attempt budget or extends the share window.
struct ControlCode {
    private(set) var digits: String
    private(set) var expires: ContinuousClock.Instant
    private(set) var attempts = 0
    private let closes: ContinuousClock.Instant
    private var request: UUID?
    var exhausted: Bool { attempts >= 5 }
    var checking: Bool { request != nil }

    init(now: ContinuousClock.Instant) {
        expires = now + .seconds(60)
        closes = now + .seconds(300)
        digits = Self.generate()
    }

    private static func generate() -> String {
        String(format: "%06d", Int.random(in: 0..<1_000_000))
    }

    mutating func rotate(at now: ContinuousClock.Instant) -> Bool {
        guard now < closes, !exhausted || checking else { return false }
        if now >= expires {
            guard !exhausted else { return false }
            let old = digits
            repeat { digits = Self.generate() } while digits == old
            expires = min(now + .seconds(60), closes)
            request = nil
        }
        return true
    }

    mutating func reserve(at now: ContinuousClock.Instant) -> UUID? {
        guard now < expires, request == nil, !exhausted else { return nil }
        attempts += 1
        let id = UUID()
        request = id
        return id
    }

    func current(_ id: UUID, at now: ContinuousClock.Instant) -> Bool {
        id == request && now < expires
    }

    mutating func release(_ id: UUID) {
        if request == id { request = nil }
    }
}
