import Foundation

struct Picture: Codable, Equatable, Hashable {
    enum Resolution: String, Codable, CaseIterable { case auto, hd, fullHD, qhd }
    enum Rate: Int, Codable, CaseIterable { case auto = 0, thirty = 30, sixty = 60 }
    var resolution = Resolution.auto
    var rate = Rate.auto
}

// The peer advertises pairs. Auto is a wildcard constraint, never a measured result.
struct PictureCapabilities: Equatable {
    let pairs: Set<Picture>

    func supports(_ request: Picture) -> Bool {
        if pairs.isEmpty { return request == Picture() }
        return pairs.contains {
            (request.resolution == .auto || $0.resolution == request.resolution) &&
            (request.rate == .auto || $0.rate == request.rate)
        }
    }

    static let unknown = Self(pairs: [])
    static let demo = Self(pairs: [
        Picture(resolution: .hd, rate: .thirty), Picture(resolution: .hd, rate: .sixty),
        Picture(resolution: .fullHD, rate: .thirty), Picture(resolution: .fullHD, rate: .sixty),
        Picture(resolution: .qhd, rate: .thirty)
    ])
}

struct PictureState: Equatable {
    enum Status { case unverified, applying, applied, unsupported, failed }
    let capabilities: PictureCapabilities
    private(set) var requested: Picture
    private(set) var applied: Picture?
    private(set) var measuredFPS: Double?
    private(set) var status: Status = .unverified
    private(set) var requestID: UUID?
    private var confirmed: Picture

    init(target: Picture, capabilities: PictureCapabilities) {
        self.capabilities = capabilities
        self.requested = target
        self.confirmed = target
    }

    mutating func request(_ value: Picture) -> UUID? {
        requestID = nil
        guard !capabilities.pairs.isEmpty, capabilities.supports(value) else {
            requested = confirmed
            status = capabilities.pairs.isEmpty ? .unverified : .unsupported
            return nil
        }
        requested = value
        status = .applying
        requestID = UUID()
        return requestID
    }

    mutating func resolve(_ id: UUID, applied value: Picture?) {
        guard requestID == id else { return }
        requestID = nil
        guard let value, capabilities.pairs.contains(value),
              PictureCapabilities(pairs: [value]).supports(requested) else {
            requested = confirmed
            status = .failed
            return
        }
        applied = value
        confirmed = requested
        measuredFPS = nil
        status = .applied
    }

    mutating func cancel() {
        guard requestID != nil else { return }
        requestID = nil
        requested = confirmed
        status = applied == nil ? .unverified : .applied
    }

    mutating func measure(fps: Double?) {
        measuredFPS = fps.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
    }
}
