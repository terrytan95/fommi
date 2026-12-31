// swiftc -swift-version 6 WidgetShared/WidgetCatalog.swift Widgets/ComputerIntent.swift Tests/WidgetChecks/main.swift -o .build/widget-checks
import Foundation
import WidgetKit

// Exercise the real options query without reading or modifying a user's keychain.
enum WidgetKeychain {
    static let devices = (1...20).map {
        WidgetComputer(id: UUID(), displayName: "Desk \($0)", kind: .mini, hideNames: false)
    }
    static func read() -> WidgetCatalog? {
        WidgetCatalog(recent: [devices[1], devices[0]], others: Array(devices.dropFirst(2)))
    }
}
let devices = WidgetKeychain.devices
let ids = devices.map(\.id)
let catalog = WidgetKeychain.read()!
let stale = UUID()
let query = ComputerQuery()
let options = try await query.suggestedEntities()
guard options.map(\.id) == catalog.all.map(\.id) else {
    print("Incomplete picker: \(options.count) of \(catalog.all.count) saved computers")
    exit(1)
}
let matches = try await query.entities(matching: "desk 20")
precondition(matches.map(\.id) == [ids[19]])
let restored = try await query.entities(for: [ids[19], stale, ids[1]])
precondition(restored.map(\.computer) == [devices[19], nil, devices[1]])

let intent = ComputerIntent()
intent.mode = .custom
intent.first = options[19]
intent.second = options[18]
intent.third = options[17]
intent.fourth = options[16]
intent.fifth = options[15]
intent.sixth = options[14]
for (family, limit) in [(WidgetFamily.systemSmall, 1), (.systemMedium, 3), (.systemLarge, 6)] {
    let auto = catalog.computers(for: .automatic, limit: limit)
    precondition(auto == Array(catalog.all.prefix(limit)))
    precondition(catalog.computers(for: .last, limit: limit) == [devices[1]])
    let picked = Array(ids.reversed().prefix(6))
    let entry = ComputerEntry(configuration: intent, family: family, catalog: catalog)
    precondition(entry.computers.map(\.id) == Array(picked.prefix(limit)))
    precondition(entry.destination == (limit == 1 ? .computer(ids[19]) : .open))
}
precondition(ComputerEntry(configuration: intent, family: .systemSmall, catalog: nil).destination == .open)
let last = ComputerIntent()
last.mode = .last
precondition(ComputerEntry(configuration: last, family: .systemSmall, catalog: nil).destination == .last)
precondition(ComputerEntry(configuration: last, family: .systemLarge, catalog: catalog).destination == .computer(ids[1]))
let empty = WidgetCatalog(recent: [], others: [])
precondition(ComputerEntry(configuration: last, family: .systemLarge, catalog: empty).destination == .open)
let slots = WidgetCatalog.Selection.custom([ids[19], ids[19], stale, nil, ids[10], ids[5]])
precondition(catalog.computers(for: slots, limit: 6).map(\.id) == [ids[19], ids[10], ids[5]])
precondition(catalog.computers(for: slots, limit: 3).map(\.id) == [ids[19]])
precondition(catalog.computers(for: .custom([nil, stale]), limit: 3).isEmpty)
precondition(WidgetCatalog(recent: [], others: devices).computers(for: .last, limit: 1).isEmpty)

let route = WidgetRoute.computer(ids[1])
for accepted in [route, .last, .open] { precondition(WidgetRoute(accepted.value) == accepted) }
for value in ["https://open/last", "192.0.2.1", "last?address=input", "last/", "last#x",
              route.value + "/extra", route.value + "#", ""] {
    precondition(WidgetRoute(value) == nil, value)
}
func mustNotRead() -> UUID? { fatalError("Unexpected recent device lookup") }
for request in [route, .last, .open] {
    precondition(request.target(ready: false, last: mustNotRead(), saved: { _ in fatalError() }) == nil)
}
precondition(route.target(ready: true, last: mustNotRead(), saved: ids.contains) == ids[1])
precondition(WidgetRoute.open.target(ready: true, last: mustNotRead(), saved: ids.contains) == nil)
precondition(WidgetRoute.last.target(ready: true, last: ids[0], saved: ids.contains) == ids[0])
precondition(WidgetRoute.last.target(ready: true, last: nil, saved: ids.contains) == nil)
precondition(WidgetRoute.computer(stale).target(ready: true, last: ids[1], saved: ids.contains) == nil)

let hidden = WidgetComputer(id: ids[0], displayName: "Private", kind: .pc, hideNames: true)
precondition(hidden.name == nil)
for input in ["192.0.2.1", "Office (192.0.2.1)", "host.local", "[2001:db8::1]", "fe80::1%en0",
              "https://example.org", "Desk\nPC", "192．0．2．1"] {
    precondition(WidgetComputer(id: UUID(), displayName: input, kind: .desktop, hideNames: false).name == nil)
}
let payload = try JSONEncoder().encode(WidgetCatalog(recent: [hidden], others: [devices[1]]))
let json = try JSONSerialization.jsonObject(with: payload) as! [String: [[String: String]]]
precondition(Set(json.keys) == ["recent", "others"])
precondition(Set(json["recent"]![0].keys) == ["id", "kind"])
precondition(Set(json["others"]![0].keys) == ["id", "kind", "name"])
precondition(WidgetCatalog.decode(payload)?.all == [hidden, devices[1]])
let duplicate = try JSONEncoder().encode(WidgetCatalog(recent: [hidden], others: [hidden]))
precondition(WidgetCatalog.decode(duplicate) == nil)
let invalid = String(decoding: payload, as: UTF8.self).replacingOccurrences(of: "Desk 2", with: "192.0.2.1")
precondition(WidgetCatalog.decode(Data(invalid.utf8)) == nil)
precondition(WidgetCatalog.decode(Data()) == nil)
print("Passed widget selection, routes, lock guard and data minimization checks")
