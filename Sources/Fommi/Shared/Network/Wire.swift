import Foundation

// One length-prefixed JSON header, then exactly the declared number of encoded bytes.
// Only a controller may read a picture or negotiated PCM body.
struct Packet: Codable, Sendable {
    enum Kind: String, Codable {
        case lane, burst, cursor, probe, hello, offer, grant, pull, frame, input, unsupported, end, denied, captureFailed, busy
        case pair, paired, cableOffer, availability, availabilityReply
        case codeStart, codeReply, codeProof
        case requestReveal, clipboard, clipboardResult, clipboardRead, clipboardReply
        case audioRequest, audioStop, audio
        case filesReady, file
        case relayOpen, relayDeliver, relayReady
    }
    static let port: UInt16 = 49271
    static let maxHeader = 8192
    static let maxImage = 4 * 1024 * 1024
    let type: Kind
    var choices: [Picture]?
    var picture: Picture?
    var control: Bool?
    var input: RemoteInput?
    var size: Int?
    var profile: String?
    var supports480p: Bool?
    var acceptsClipboard: Bool?
    var sharesClipboard: Bool?
    var clipboardID: UUID?
    var systemAudio: Bool?
    var audioID: UUID?
    var acceptsFiles: Bool?
    var file: FileMessage?
    var clipboardText: Data?
    enum ClipboardResult: String, Codable { case copied, disabled, retry }
    var clipboardResult: ClipboardResult?
    var ticket: Data?
    var trust: Bool?
    var acceptsDeviceName: Bool?
    var deviceName: String?
    // Optional extensions ignored by older peers. Never confer trust.
    var requestName: String?
    var requestCommitment: Data?
    var requestChallenge: Data?
    var requestNonce: Data?
    var cable: CableOffer?
    var desktopOptions: DesktopOptions?
    var editingText: Bool?
    // Legacy video permits two ordered pulls. Adaptive controllers may use up to five.
    // Absent on older peers, which always use one outstanding JPEG request.
    enum Video: String, Codable, Sendable {
        case jpeg, h264, hevc

        var label: String {
            switch self { case .jpeg: "JPEG"; case .h264: "H.264"; case .hevc: "H.265" }
        }

        var fallback: Self? {
            switch self { case .jpeg: nil; case .h264: .jpeg; case .hevc: .h264 }
        }

        func supports(_ codec: Self) -> Bool { self == .hevc || self == codec || codec == .jpeg }
    }
    var video: Video?
    var parameters: VideoParameters?
    var adaptive: Bool?
    var budget: Int?
    var cursor: CursorPosition?
    var probe: UUID?
    var encodeMS: Double?
    var datagrams: Bool?
    var laneID: UUID?
    var burst: BurstHeader?
    var resetVideo: Bool?
    var refinement: Bool?
    var quality: StreamQuality?
    var patch: FramePatch?
    // Optional on the outer handshake only. Older bridges omit the acknowledgement.
    var relayVideo: Bool?
    // Echoing a relay limit opts into paced delivery and in-session recovery.
    var burstLimit: Int?
    // Separate opt-in keeps the legacy 8...32 relay contract unchanged.
    var fragmentLimit: Int?
    var cursorSerial: UInt64?

    // Compact profile keeps the offer within 8 KiB and readable by older controllers.
    static func offer(_ capabilities: PictureCapabilities) -> Packet {
        if capabilities == .jpeg || capabilities == .jpegV2 {
            return Packet(type: .offer, choices: PictureCapabilities.basicModes, profile: "jpeg-2",
                          supports480p: capabilities == .jpeg ? true : nil)
        }
        return Packet(type: .offer, choices: Array(capabilities.pairs))
    }

    var pictureOffer: PictureCapabilities? {
        guard type == .offer, let choices, !choices.isEmpty else { return nil }
        let pairs = Set(choices)
        guard pairs.count == choices.count, pairs.isSubset(of: PictureCapabilities.jpeg.pairs) else { return nil }
        if profile == "jpeg-2" {
            guard pairs == PictureCapabilities.legacy.pairs else { return nil }
            return supports480p == true ? .jpeg : .jpegV2
        }
        return PictureCapabilities(pairs: pairs)
    }

    func encode(body: Data? = nil) throws -> Data {
        guard size == body?.count, validSize else { throw Problem.incompatible }
        let encoder = JSONEncoder()
        if clipboardText != nil || type == .file { encoder.outputFormatting = .withoutEscapingSlashes }
        let json = try encoder.encode(self)
        guard json.count <= Self.maxHeader else { throw Problem.incompatible }
        var count = UInt32(json.count).bigEndian
        var data = withUnsafeBytes(of: &count) { Data($0) }
        data.append(json)
        if let body { data.append(body) }
        return data
    }

    private var validSize: Bool {
        if let systemAudio, !systemAudio || type != .offer { return false }
        if (audioID != nil) != (type == .audioRequest || type == .audioStop || type == .audio) { return false }
        if audioID != nil, input != nil || control != nil || ticket != nil || picture != nil || choices != nil ||
            profile != nil || cable != nil || desktopOptions != nil || editingText != nil { return false }
        if let supports480p, !supports480p || type != .offer || profile != "jpeg-2" { return false }
        if let acceptsClipboard, !acceptsClipboard || type != .offer { return false }
        if let acceptsFiles, !acceptsFiles || type != .offer { return false }
        if (type == .file) != (file != nil) { return false }
        if type == .file || type == .filesReady {
            guard size == nil, input == nil, picture == nil, choices == nil, control == nil,
                  profile == nil, ticket == nil, cable == nil, desktopOptions == nil, editingText == nil else { return false }
            if case .chunk(_, let bytes) = file?.action, bytes.count > FileMessage.chunkSize { return false }
        }
        if let sharesClipboard, !sharesClipboard || type != .offer { return false }
        if (type == .clipboardResult) != (clipboardResult != nil) { return false }
        if type == .clipboardRead || type == .clipboardReply {
            // A reply without text reports failure without revealing what is on the board.
            guard clipboardID != nil, type == .clipboardReply || clipboardText == nil,
                  input == nil, control == nil, picture == nil, choices == nil, ticket == nil,
                  profile == nil, cable == nil, desktopOptions == nil, editingText == nil else { return false }
        } else if clipboardID != nil || (type == .clipboard) != (clipboardText != nil) {
            return false
        }
        if let clipboardText, Self.plainText(clipboardText) == nil { return false }
        if (requestName == nil) != (requestCommitment == nil) { return false }
        if let requestName, type != .hello || !PairDigits.validName(requestName) || requestCommitment?.count != 32 { return false }
        if let requestChallenge, requestChallenge.count != 32 || type != .offer || trust != nil { return false }
        if (type == .requestReveal) != (requestNonce != nil) { return false }
        if let requestNonce, requestNonce.count != 32 || ticket != nil || input != nil || control != nil ||
            choices != nil || picture != nil || cable != nil || desktopOptions != nil || editingText != nil || profile != nil { return false }
        if let fragmentLimit {
            guard (8...96).contains(fragmentLimit), datagrams == true,
                  (type == .offer && adaptive == true) || (type == .pull && budget != nil) else { return false }
        }
        if let cursorSerial, type != .cursor || cursorSerial == 0 { return false }
        if let burstLimit {
            guard (8...32).contains(burstLimit), datagrams == true,
                  (type == .offer && adaptive == true) || (type == .pull && budget != nil)
            else { return false }
        }
        if let relayVideo, !relayVideo || ![.relayOpen, .relayDeliver, .relayReady].contains(type) { return false }
        if type == .relayOpen || type == .relayDeliver || type == .relayReady {
            return (type == .relayReady ? ticket == nil : ticket?.count == 32)
                && size == nil && input == nil && picture == nil && choices == nil && profile == nil
                && control == nil && trust == nil && video == nil && parameters == nil && cable == nil
                && desktopOptions == nil && editingText == nil && acceptsDeviceName == nil && deviceName == nil
                && adaptive == nil && budget == nil && cursor == nil && probe == nil && encodeMS == nil
                && datagrams == nil && laneID == nil && burst == nil && resetVideo == nil
                && refinement == nil && quality == nil && patch == nil
        }
        if let refinement, !refinement || type != .offer { return false }
        if quality != nil && (type != .pull || budget == nil) { return false }
        if let patch, type != .frame || !patch.valid || parameters != nil || picture == nil ||
            (size ?? 0) > FramePatch.maximum { return false }
        if let datagrams, !datagrams || (type != .offer && type != .pull) { return false }
        if let resetVideo, !resetVideo || type != .pull { return false }
        if (type == .lane) != (laneID != nil) || (type == .burst) != (burst != nil) { return false }
        if let burst, !burst.valid || parameters == nil || picture == nil { return false }
        if let adaptive, !adaptive || type != .offer { return false }
        if let budget, type != .pull || !(35...100).contains(budget) { return false }
        if (type == .cursor) != (cursor != nil) || cursor?.valid == false { return false }
        if (type == .probe) != (probe != nil) { return false }
        if let encodeMS, (type != .frame && type != .burst) || !(0...10_000).contains(encodeMS) { return false }
        if let acceptsDeviceName, !acceptsDeviceName || type != .codeReply || trust != true { return false }
        if let deviceName, type != .codeProof || !PairDigits.validName(deviceName) { return false }
        if let trust, !trust || ![Kind.codeStart, .codeReply, .hello, .offer].contains(type) { return false }
        if type == .codeStart || type == .codeReply || type == .codeProof {
            return (1...1024).contains(ticket?.count ?? 0) && (type == .codeStart || video == nil)
                && size == nil && input == nil && picture == nil && choices == nil && profile == nil
                && cable == nil && desktopOptions == nil && editingText == nil && control == nil && parameters == nil
        }
        if video != nil && type != .hello && type != .offer && !(type == .pull && picture != nil) { return false }
        if let parameters, (type != .frame && type != .burst) || !parameters.valid { return false }
        if type == .availability || type == .availabilityReply {
            return (type == .availabilityReply) == (control != nil) && size == nil && input == nil
                && picture == nil && choices == nil && profile == nil && ticket == nil && cable == nil
                && desktopOptions == nil && editingText == nil
        }
        if type == .audio {
            guard let size else { return false }
            return (2...SystemAudioBuffer.maxBytes).contains(size) && size.isMultiple(of: 2)
        }
        return type == .frame ? (1...Self.maxImage).contains(size ?? 0) : size == nil
    }

    static func plainText(_ bytes: Data) -> String? {
        guard (1...4096).contains(bytes.count), !bytes.contains(0) else { return nil }
        return String(data: bytes, encoding: .utf8)
    }

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= maxHeader, let packet = try? JSONDecoder().decode(Self.self, from: data),
              packet.validSize else { throw Problem.incompatible }
        return packet
    }
}

// Optional pull hints for the Mac host. Only an approved controller can request either.
struct DesktopOptions: Codable, Equatable, Sendable {
    let keyboardForText: Bool
    let fillWindows: Bool
}

struct RemoteInput: Codable, Equatable, Sendable {
    enum Kind: String, Codable { case move, down, up, wheel, keyDown, keyUp, text, release }
    let kind: Kind
    var x: Double?
    var y: Double?
    var code: Int?
    var text: String?

    var valid: Bool {
        switch kind {
        case .move, .down, .up:
            guard let x, let y, (0...1).contains(x), (0...1).contains(y) else { return false }
            return kind == .move || code == 0 || code == 1
        case .wheel:
            guard let code, code != 0, (-1200...1200).contains(code) else { return false }
            if let x, let y { return (0...1).contains(x) && (0...1).contains(y) }
            return x == nil && y == nil
        case .keyDown, .keyUp:
            // USB HID keyboard usages, including left and right modifiers.
            return (4...82).contains(code ?? 0) || (224...231).contains(code ?? 0)
        case .text:
            guard let text, (1...512).contains(text.utf8.count) else { return false }
            return !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        case .release: return true
        }
    }
}

// The host, not the remote controller, owns this state. No press survives its session.
struct HeldInput {
    private(set) var keys = Set<Int>()
    private(set) var buttons = Set<Int>()
    private(set) var x = 0.0
    private(set) var y = 0.0

    mutating func accept(_ event: RemoteInput) -> Bool {
        guard event.valid else { return false }
        switch event.kind {
        case .down, .up, .move:
            x = event.x!
            y = event.y!
            if event.kind == .down { return buttons.insert(event.code!).inserted }
            if event.kind == .up { return buttons.remove(event.code!) != nil }
        case .keyDown: keys.insert(event.code!)
        case .keyUp: return keys.remove(event.code!) != nil
        case .release: return false
        default: break
        }
        return true
    }

    mutating func releases() -> [RemoteInput] {
        defer { self = HeldInput() }
        return buttons.sorted().map { RemoteInput(kind: .up, x: x, y: y, code: $0) }
            + keys.sorted().map { RemoteInput(kind: .keyUp, code: $0) }
    }
}
