import Foundation

struct Picture: Codable, Equatable, Hashable {
    enum Resolution: String, Codable, CaseIterable {
        case auto
        case r640x360 = "640x360"
        case r800x450 = "800x450"
        case r800x600 = "800x600"
        case r854x480 = "854x480"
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

        static let presets: [Self] = [.auto, .r854x480, .hd, .fullHD, .r3840x2160]
        static let menuOrder = presets + allCases.filter { !presets.contains($0) }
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
    // Auto replies must stay within the original five choices for older controllers.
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
    static let jpegV2 = Self(pairs: jpeg.pairs.filter { $0.resolution != .r854x480 })
    static let unknown = Self(pairs: [])
    static let demo = jpeg

    // Ask explicitly so a host does not need to guess which catalog the viewer understood.
    func controllerRequest(_ target: Picture) -> Picture {
        guard target.rate == .auto else { return target }
        let sixty = Picture(resolution: target.resolution, rate: .sixty)
        return supports(sixty) ? sixty : target
    }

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

    mutating func updateAutomatic(_ value: Picture) {
        guard requestID == nil, requested.resolution == .auto || requested.rate == .auto,
              applied != nil, capabilities.pairs.contains(value),
              PictureCapabilities(pairs: [value]).supports(requested) else { return }
        applied = value
        measuredFPS = nil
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

// Auto follows the physical viewport. Never change the user's saved size or rate.
struct MobilePictureTarget {
    private static let sizes: [[Picture.Resolution]] = [
        [.r960x540, .hd, .r1600x900, .fullHD, .qhd, .r3840x2160],
        [.r1024x768, .r1280x800, .r1440x900, .r1920x1200, .r2560x1600, .r3840x2160],
        [.r1024x768, .r1280x960, .r1600x1200, .r2048x1536, .r2880x1800, .r3840x2160]
    ]
    static let topTier = sizes[0].count - 1
    private static let edges: [CGFloat] = [1000, 1360, 1640, 2048, 2880]
    private var previous = (quality: StreamQuality.balanced, tier: 0, aspect: CGFloat.zero)
    private var limit = Self.topTier
    private var slow = 0
    private var fast = 0

    mutating func request(_ preference: Picture, choices: PictureCapabilities, viewport: CGSize?, aspect: CGFloat,
                          quality: StreamQuality = .balanced, maxTier: Int = Self.topTier) -> Picture {
        let result = choices.controllerRequest(preference)
        guard preference.resolution == .auto, let viewport,
              viewport.width.isFinite, viewport.width > 0, viewport.height.isFinite, viewport.height > 0,
              aspect.isFinite, aspect > 0 else {
            previous = (quality, 0, 0)
            return result
        }
        // Even-pixel rounding can put the same desktop on alternate sides of an aspect boundary.
        let stableAspect = previous.aspect > 0 && abs(aspect - previous.aspect) < 0.01 ? previous.aspect : aspect
        let sizes = Self.sizes[stableAspect >= 1.7 ? 0 : stableAspect >= 1.5 ? 1 : 2]
        let longEdge = max(viewport.width, viewport.height)
        // The viewport already includes zoom. Leave room for small glyphs on both axes.
        let desired = Self.edges.indices.first { tier in
            // Upgrade immediately, but require a clear shrink before stepping back down.
            let margin: CGFloat = previous.quality == quality && tier < previous.tier ? 0.96 : 1
            if quality == .detail {
                let box = sizes[tier].box
                return viewport.width * 1.1 <= box.width * margin && viewport.height * 1.1 <= box.height * margin
            }
            return longEdge <= Self.edges[tier] * margin
        } ?? Self.topTier
        previous = (quality, desired, stableAspect)
        for resolution in sizes.prefix(min(desired, limit, maxTier, quality.maxAutoTier) + 1).reversed() {
            let candidate = Picture(resolution: resolution, rate: result.rate)
            if choices.supports(candidate) { return candidate }
        }
        return result
    }

    // Wait for sustained motion, back off after two slow intervals and recover more gradually.
    mutating func observe(fps: Double, applied: Picture, continuous: Bool) {
        let target = min(60.0, Double(applied.rate.rawValue))
        guard continuous, target > 0, fps.isFinite else { slow = 0; fast = 0; return }
        slow = fps < target * 0.68 ? slow + 1 : 0
        fast = fps >= target * 0.90 ? fast + 1 : 0
        if slow >= 2, let tier = Self.sizes.compactMap({ $0.firstIndex(of: applied.resolution) }).first {
            limit = max(0, tier - 1)
            slow = 0
        }
        if fast >= 8 { limit = min(Self.topTier, limit + 1); fast = 0 }
    }
}

// v1 readers understand only the original three sizes and 30/60 fps.
// Keep new settings in optional fields for disk only. Wire values stay exact.
extension Picture {
    static let libraryFormat = CodingUserInfoKey(rawValue: "Fommi.library.v1")!
    private enum Field: String, CodingKey { case resolution, rate, limitToFifteen, preferredSize, preferredRate, prefer480p }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Field.self)
        let library = encoder.userInfo[Self.libraryFormat] as? Bool == true
        if library && ![.auto, .hd, .fullHD, .qhd].contains(resolution) {
            try box.encode(Resolution.auto, forKey: .resolution)
            if resolution == .r854x480 { try box.encode(true, forKey: .prefer480p) }
            else { try box.encode(resolution, forKey: .preferredSize) }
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
        if resolution == .auto {
            if try box.decodeIfPresent(Bool.self, forKey: .prefer480p) == true { resolution = .r854x480 }
            else { resolution = try box.decodeIfPresent(Resolution.self, forKey: .preferredSize) ?? .auto }
        }
        if rate == .auto {
            if try box.decodeIfPresent(Bool.self, forKey: .limitToFifteen) == true { rate = .fifteen }
            else { rate = try box.decodeIfPresent(Rate.self, forKey: .preferredRate) ?? .auto }
        }
    }
}
