import AppIntents
import Foundation
import WidgetKit

enum ComputerMode: String, AppEnum {
    case automatic, last, custom

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Show")
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: "Recent first", .last: "Last connected", .custom: "Custom"
    ]
}

struct SavedComputer: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Computer")
    static let defaultQuery = ComputerQuery()

    let id: UUID
    let computer: WidgetComputer?

    var displayRepresentation: DisplayRepresentation {
        guard let computer else { return DisplayRepresentation(title: "Unavailable") }
        return DisplayRepresentation(title: "\(computer.title)", subtitle: "\(computer.shortID)",
                                     image: .init(systemName: computer.symbol))
    }
}

struct ComputerQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [SavedComputer] {
        let computers = WidgetKeychain.read()?.all ?? []
        return identifiers.map { id in
            SavedComputer(id: id, computer: computers.first { $0.id == id })
        }
    }

    func suggestedEntities() async throws -> [SavedComputer] {
        (WidgetKeychain.read()?.all ?? []).map { SavedComputer(id: $0.id, computer: $0) }
    }

    func entities(matching string: String) async throws -> [SavedComputer] {
        try await suggestedEntities().filter {
            string.isEmpty || $0.computer?.title.localizedCaseInsensitiveContains(string) == true ||
                $0.id.uuidString.localizedCaseInsensitiveContains(string)
        }
    }
}

extension WidgetComputer {
    var shortID: String { String(id.uuidString.prefix(6)) }
    var title: String { name ?? String(localized: "Computer \(shortID)") }
    var symbol: String {
        switch kind {
        case .mini: "macmini"
        case .pc: "pc"
        case .desktop: "desktopcomputer"
        case .laptop: "laptopcomputer"
        }
    }
}

struct ComputerIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Fommi computers"

    @Parameter(title: "Show", default: .automatic) var mode: ComputerMode
    @Parameter(title: "Computer 1") var first: SavedComputer?
    @Parameter(title: "Computer 2") var second: SavedComputer?
    @Parameter(title: "Computer 3") var third: SavedComputer?
    @Parameter(title: "Computer 4") var fourth: SavedComputer?
    @Parameter(title: "Computer 5") var fifth: SavedComputer?
    @Parameter(title: "Computer 6") var sixth: SavedComputer?

    static var parameterSummary: some ParameterSummary {
        When(\.$mode, .equalTo, .custom) {
            Switch(.widgetFamily) {
                Case(.systemSmall) {
                    Summary { \.$mode; \.$first }
                }
                Case(.systemMedium) {
                    Summary { \.$mode; \.$first; \.$second; \.$third }
                }
                DefaultCase {
                    Summary { \.$mode; \.$first; \.$second; \.$third; \.$fourth; \.$fifth; \.$sixth }
                }
            }
        } otherwise: {
            Summary { \.$mode }
        }
    }

    var selection: WidgetCatalog.Selection {
        switch mode {
        case .automatic: .automatic
        case .last: .last
        case .custom: .custom([first, second, third, fourth, fifth, sixth].map { $0?.id })
        }
    }
}

struct ComputerEntry: TimelineEntry {
    let date = Date()
    let mode: ComputerMode
    let computers: [WidgetComputer]
    let fallback: WidgetRoute

    init(configuration: ComputerIntent, family: WidgetFamily, catalog: WidgetCatalog?) {
        mode = configuration.mode
        let limit = family == .systemSmall ? 1 : family == .systemMedium ? 3 : 6
        computers = catalog?.computers(for: configuration.selection, limit: limit) ?? []
        fallback = catalog == nil && mode == .last ? .last : .open
    }

    var destination: WidgetRoute {
        guard computers.count == 1, let computer = computers.first else { return fallback }
        // A named tile must never silently retarget a different computer.
        return .computer(computer.id)
    }
}
