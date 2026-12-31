import Foundation

enum WidgetRoute: Equatable, Sendable {
    case open, last, computer(UUID)

    var value: String {
        switch self {
        case .open: "open"
        case .last: "last"
        case let .computer(id): id.uuidString
        }
    }

    init?(_ value: String) {
        switch value {
        case "open": self = .open
        case "last": self = .last
        default:
            guard let id = UUID(uuidString: value), id.uuidString == value else { return nil }
            self = .computer(id)
        }
    }

    func target(ready: Bool, last: @autoclosure () -> UUID?, saved: (UUID) -> Bool) -> UUID? {
        guard ready else { return nil }
        let candidate: UUID? = switch self {
        case .open: nil
        case .last: last()
        case let .computer(id): id
        }
        guard let candidate, saved(candidate) else { return nil }
        return candidate
    }
}

struct WidgetComputer: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable { case mini, pc, laptop, desktop }
    let id: UUID
    let name: String?
    let kind: Kind

    init(id: UUID, displayName: String, kind: Kind, hideNames: Bool) {
        self.id = id
        self.kind = kind
        name = hideNames ? nil : Self.safeName(displayName)
    }

    static func safeName(_ displayName: String) -> String? {
        // Suggested names can be literal endpoints. Also exclude embedded addresses and URLs.
        let text = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = !text.isEmpty && text.utf8.count <= 256 &&
            text.rangeOfCharacter(from: .controlCharacters) == nil &&
            text.rangeOfCharacter(from: CharacterSet(charactersIn: ".:/@\\。．：")) == nil
        return safe ? text : nil
    }
}

struct WidgetCatalog: Codable, Equatable, Sendable {
    static let kind = "FommiComputers"

    let recent: [WidgetComputer]
    let others: [WidgetComputer]
    var all: [WidgetComputer] { recent + others }

    static func decode(_ data: Data) -> Self? {
        guard let catalog = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        var seen = Set<UUID>()
        for device in catalog.all {
            guard seen.insert(device.id).inserted,
                  device.name.flatMap(WidgetComputer.safeName) == device.name else { return nil }
        }
        return catalog
    }

    enum Selection {
        case automatic, last, custom([UUID?])
    }

    func computers(for selection: Selection, limit: Int) -> [WidgetComputer] {
        switch selection {
        case .automatic: return Array(all.prefix(limit))
        case .last: return Array(recent.prefix(1))
        case let .custom(slots):
            let choices = all
            var seen = Set<UUID>()
            return slots.prefix(limit).compactMap { id in
                guard let id, seen.insert(id).inserted else { return nil }
                return choices.first { $0.id == id }
            }
        }
    }
}
