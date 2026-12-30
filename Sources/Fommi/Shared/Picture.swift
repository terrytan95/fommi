import Foundation

struct Picture: Codable, Equatable, Hashable {
    enum Resolution: String, Codable, CaseIterable {
        case auto
        case r640x360 = "640x360"
        case r800x450 = "800x450"
        case r800x600 = "800x600"
        case r960x540 = "960x540"
        case r1024x576 = "1024x576"
        case r1024x768 = "1024x768"
        case r1152x648 = "1152x648"
        case hd
        case r1280x800 = "1280x800"
        case r1280x960 = "1280x960"
        case r1280x1024 = "1280x1024"
        case r1366x768 = "1366x768"
        case r1440x900 = "1440x900"
        case r1536x864 = "1536x864"
        case r1600x900 = "1600x900"
        case r1600x1200 = "1600x1200"
        case r1680x1050 = "1680x1050"
        case fullHD
        case r1920x1200 = "1920x1200"
        case r2048x1152 = "2048x1152"
        case r2048x1536 = "2048x1536"
        case r2560x1080 = "2560x1080"
        case qhd
        case r2560x1600 = "2560x1600"
        case r2880x1800 = "2880x1800"
        case r3200x1800 = "3200x1800"
        case r3440x1440 = "3440x1440"
        case r3840x2160 = "3840x2160"
    }

    enum Rate: Int, Codable, CaseIterable {
        case auto = 0, ten = 10, fifteen = 15, twenty = 20, twentyFour = 24, twentyFive = 25
        case thirty = 30, forty = 40, fortyFive = 45, fortyEight = 48, fifty = 50, sixty = 60
        case seventyFive = 75, ninety = 90, hundred = 100, oneTwenty = 120, oneFortyFour = 144, oneSixtyFive = 165
    }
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

    // These are bounding boxes and pacing limits, not promises about delivered FPS.
    // The first five choices keep Auto stable for peers with the original profile.
    static let basicModes = [
        Picture(resolution: .fullHD, rate: .thirty), Picture(resolution: .fullHD, rate: .fifteen),
        Picture(resolution: .hd, rate: .thirty), Picture(resolution: .hd, rate: .fifteen),
        Picture(resolution: .qhd, rate: .fifteen)
    ]
    static let legacy = Self(pairs: Set(basicModes))
    private static let preferred: [Picture] = {
        let sizes = [Picture.Resolution.fullHD] + Picture.Resolution.allCases.filter { $0 != .auto && $0 != .fullHD }
        let rates = [Picture.Rate.thirty] + Picture.Rate.allCases.filter { $0 != .auto && $0 != .thirty }
        return basicModes + sizes.flatMap { size in
            rates.map { Picture(resolution: size, rate: $0) }.filter { !legacy.pairs.contains($0) }
        }
    }()
    static let jpeg = Self(pairs: Set(preferred))
    static let unknown = Self(pairs: [])
    static let demo = jpeg

    func select(_ target: Picture) -> Picture? {
        if target.rate != .auto && target.resolution != .auto { return pairs.contains(target) ? target : nil }
        return Self.preferred.first {
            (target.resolution == .auto || target.resolution == $0.resolution) &&
            (target.rate == .auto || target.rate == $0.rate) && pairs.contains($0)
        }
    }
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

// v1 readers understand only the original three sizes and 30/60 fps.
// Keep new settings in optional fields for disk only. Wire values stay exact.
extension Picture {
    static let libraryFormat = CodingUserInfoKey(rawValue: "Fommi.library.v1")!
    private enum Field: String, CodingKey { case resolution, rate, limitToFifteen, preferredSize, preferredRate }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Field.self)
        let library = encoder.userInfo[Self.libraryFormat] as? Bool == true
        if library && ![.auto, .hd, .fullHD, .qhd].contains(resolution) {
            try box.encode(Resolution.auto, forKey: .resolution)
            try box.encode(resolution, forKey: .preferredSize)
        } else { try box.encode(resolution, forKey: .resolution) }
        if library && ![.auto, .thirty, .sixty].contains(rate) {
            try box.encode(Rate.auto, forKey: .rate)
            if rate == .fifteen { try box.encode(true, forKey: .limitToFifteen) }
            else { try box.encode(rate, forKey: .preferredRate) }
        } else { try box.encode(rate, forKey: .rate) }
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Field.self)
        resolution = try box.decode(Resolution.self, forKey: .resolution)
        rate = try box.decode(Rate.self, forKey: .rate)
        guard decoder.userInfo[Self.libraryFormat] as? Bool == true else { return }
        if resolution == .auto { resolution = try box.decodeIfPresent(Resolution.self, forKey: .preferredSize) ?? .auto }
        if rate == .auto {
            if try box.decodeIfPresent(Bool.self, forKey: .limitToFifteen) == true { rate = .fifteen }
            else { rate = try box.decodeIfPresent(Rate.self, forKey: .preferredRate) ?? .auto }
        }
    }
}
