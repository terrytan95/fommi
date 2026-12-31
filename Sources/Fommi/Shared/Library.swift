import Foundation
import Network

enum DeviceKind: String, CaseIterable, Codable {
    case mini, pc, laptop, desktop

    var symbol: String {
        switch self {
        case .mini: "macmini"
        case .pc: "pc"
        case .laptop: "laptopcomputer"
        case .desktop: "desktopcomputer"
        }
    }
}

enum Route: Equatable { case lan, tailscale, subnetRouter }
enum PathStatus: Equatable {
    case unknown, checking, probing
    case recent(Outcome, address: String?, expires: ContinuousClock.Instant)
    // Only Demo supplies a simulated route.
    case unreachable, available(Route, checkedAt: Date)

    enum Outcome: Equatable {
        case replied(verified: Bool)
        case failed(Problem)
    }
}

struct Computer: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var nickname: String?
    var displayName: String { nickname ?? name }
    var addresses: [String]
    var kind: DeviceKind
    var picture: Picture?
    var lastUsed: Date?
    var bridge: BridgeRoute?

    init(id: UUID = UUID(), name: String, addresses: [String], kind: DeviceKind, nickname: String? = nil) {
        self.id = id
        self.name = name
        let alias = nickname?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.nickname = alias == "" ? nil : alias
        self.addresses = addresses
        self.kind = kind
    }

    static func suggestedName(for input: String) -> String {
        guard let host = endpoints(input)?.first else { return "" }
        if IPv4Address(host) != nil || IPv6Address(host) != nil { return host }
        let label = host.prefix { $0 != "." }
        return label.split(separator: "-").map {
            switch $0 { case "pc": "PC"; case "imac": "iMac"; case "macbook": "MacBook"; default: $0.capitalized }
        }.joined(separator: " ")
    }

    // An address is a candidate only. Pairing must bind a verified peer separately.
    static func endpoints(_ input: String) -> [String]? {
        let values = input.split(omittingEmptySubsequences: false) { $0 == "," || $0.isNewline }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard (1...8).contains(values.count) else { return nil }
        var unique = [String]()
        for address in values {
            guard !address.isEmpty, address.utf8.count <= 253,
                  address.unicodeScalars.allSatisfy({ $0.isASCII }) else { return nil }
            if IPv4Address(address) == nil && IPv6Address(address) == nil {
                let host = address.hasSuffix(".") ? String(address.dropLast()) : address
                guard host.contains(where: \.isLetter),
                      host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ part in
                          (1...63).contains(part.count) && part.first != "-" && part.last != "-"
                              && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                      }) else { return nil }
            }
            if !unique.contains(address) { unique.append(address) }
        }
        return unique
    }

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 128
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && (nickname.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 64
                && $0.rangeOfCharacter(from: .controlCharacters) == nil } ?? true)
            && Self.endpoints(addresses.joined(separator: ",")) == addresses
    }
}

struct Roles: Codable, Equatable {
    var controller = true
    var host = false
    var permissions: [Capability] { host ? [.screen, .input] : [] }
}

enum Capability: String, CaseIterable { case screen, input, localNetwork, monitor }

enum Access: Equatable {
    case unchecked, waiting, checking, available, denied, limited, askEachTime, restricted, unknown
}

struct Host {
    struct Guest: Identifiable, Equatable {
        struct AudioRequest: Identifiable, Equatable {
            let id = UUID()
            let stream: UUID
            var allowed = false
        }
        let id = UUID()
        let name: String
        var canControl: Bool
        var awaitingFrame = false
        var audio: AudioRequest?
    }

    var accepting = false
    var accountOnly = false
    var listening: Bool { accepting || accountOnly }
    var sharesClipboard = false
    var guests: [Guest] = []
    var permissions: [Capability: Access] = [:]

    var missing: [Capability] {
        [Capability.screen, .input].filter { permissions[$0] != .available }
    }

    mutating func stop(_ id: UUID) {
        guests.removeAll { $0.id == id }
    }
}

struct Library: Codable, Equatable {
    var roles = Roles()
    var finishedSetup = false
    // Missing on older installations, whose previous host pairings are unknown.
    var pairedMobile: Bool? = false
    var defaults = Picture()
    var computers = [Computer]() {
        didSet {
            guard computers.contains(where: { $0.bridge != nil }) else { return }
            let remaining = Set(computers.map(\.id))
            for old in oldValue where !remaining.contains(old.id) {
                clearRoutes(involving: old.id)
            }
        }
    }
    var favorites = [UUID]()

    var valid: Bool {
        let ids = Set(computers.map(\.id))
        return ids.count == computers.count && computers.allSatisfy(\.valid)
            && Set(favorites).isSubset(of: ids) && Set(favorites).count == favorites.count
    }

    func computer(_ id: UUID?) -> Computer? { computers.first { $0.id == id } }
    var pinned: [Computer] { favorites.compactMap(computer) }
    var recent: [Computer] {
        computers.filter { $0.lastUsed != nil }.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
    }

    func switchChoices(excluding current: UUID) -> (favorites: [Computer], recent: [Computer], others: [Computer]) {
        let excluded = Set(favorites).union([current])
        return (pinned.filter { $0.id != current },
                recent.filter { !excluded.contains($0.id) },
                computers.filter { $0.lastUsed == nil && !excluded.contains($0.id) })
    }

    func quickList(showing pending: UUID?) -> [Computer] {
        var items = Array((pinned + recent.filter { !favorites.contains($0.id) }).prefix(5))
        if let target = computer(pending), !items.contains(where: { $0.id == pending }) {
            items.insert(target, at: 0)
        }
        return Array(items.prefix(5))
    }

    mutating func clearRoutes(involving id: UUID) {
        for i in computers.indices where computers[i].id == id || computers[i].bridge?.computer == id {
            computers[i].bridge = nil
        }
    }

    mutating func update(_ id: UUID, _ change: (inout Computer) -> Void) {
        if let index = computers.firstIndex(where: { $0.id == id }) { change(&computers[index]) }
    }

    mutating func toggleFavorite(_ id: UUID) {
        guard computer(id) != nil else { return }
        if favorites.contains(id) { favorites.removeAll { $0 == id } }
        else { favorites.append(id) }
    }

    mutating func moveFavorite(_ id: UUID, by offset: Int) {
        guard let index = favorites.firstIndex(of: id), favorites.indices.contains(index + offset) else { return }
        favorites.swapAt(index, index + offset)
    }

    mutating func clearRecents() {
        for i in computers.indices { computers[i].lastUsed = nil }
    }
}
