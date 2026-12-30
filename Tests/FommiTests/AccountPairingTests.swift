import Foundation
import Testing
@testable import Fommi

private actor TestExchange: InvitationExchange {
    nonisolated let supported: Bool
    private var entries: [String: String] = [:]
    init(supported: Bool = true) { self.supported = supported }
    func publish(_ code: PairingCode) throws -> String {
        let id = UUID().uuidString
        entries[id] = try code.text()
        return id
    }
    func withdraw(_ id: String) { entries[id] = nil }
    func invitations() -> [String] { Array(entries.values) }
}

@Test func accountGroupAndInvitationWindow() {
    let group = ".dev.terrytan.Fommi.pairing"
    #expect(AccountPairing.validGroup("A123456789" + group))
    for value in ["", "dev.terrytan.Fommi", "$(AppIdentifierPrefix)" + group, "TEAM" + group,
                  "A123456789" + group + ".other", "A12345678_" + group] {
        #expect(!AccountPairing.validGroup(value))
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let id = "1800000120." + UUID().uuidString
    #expect(AccountPairing.active(id, at: now))
    #expect(!AccountPairing.active(id, at: now.addingTimeInterval(120)))
    #expect(!AccountPairing.active(id, at: now.addingTimeInterval(-31)))
    #expect(!AccountPairing.active("1800000120.not-an-id", at: now))
}

@MainActor @Test func accountRequiresAnActiveInvitationAndMatchingTLSPeer() async throws {
    let suite = "dev.terrytan.Fommi.account." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let host = Workspace(storage: storage), mobile = Workspace(storage: storage)
    let exchange = TestExchange()
    host.pairingStore = try TemporaryVault()
    mobile.pairingStore = try TemporaryVault()
    defer { host.shutdown() }
    await host.invitation.start(model: host, addresses: ["192.168.0.3"], loopbackOnly: true, account: exchange)
    try await waitFor { host.invitation.code != nil || host.invitation.issue != nil }
    let port = try #require(host.invitation.port)
    let current = try #require(host.invitation.code)
    let open = { (_: String, identity: DeviceIdentity) in
        try Link(address: "127.0.0.1", port: port, device: identity)
    }
    let other = TestExchange()
    let wrong = try PairingCode(name: "Wrong", kind: .desktop, addresses: current.addresses,
                                host: DeviceIdentity().credentials().fingerprint)
    _ = try await other.publish(wrong)
    await #expect(throws: Problem.changedPeer) { try await mobile.pairUsingAccount(other, open: open) }
    _ = try await other.publish(current)
    await #expect(throws: Problem.multipleInvitations) { try await mobile.pairUsingAccount(other, open: open) }
    #expect(mobile.pins.isEmpty && mobile.library.computers.isEmpty && !host.invitation.redeemed)

    try await mobile.pairUsingAccount(exchange, open: open)
    let saved = try #require(mobile.library.computers.first)
    #expect(mobile.pins[saved.id]?.bytes == current.fingerprint)
    #expect(mobile.paths[saved.id] == nil && saved.lastUsed == nil && !host.host.accepting)
    #expect(host.invitation.redeemed && host.invitation.port == nil)
    #expect(host.library.pairedMobile == true && mobile.session.target == nil)
    let until = ContinuousClock.now + .seconds(2)
    while !(await exchange.invitations()).isEmpty && ContinuousClock.now < until { await Task.yield() }
    #expect(await exchange.invitations().isEmpty)
    await mobile.forgetPairing(saved.id)
    #expect(mobile.pins.isEmpty && mobile.library.computers.count == 1)
    await #expect(throws: Problem.self) { try await mobile.pair(current.text(), open: open) }
    #expect(mobile.pins.isEmpty)
}

@MainActor @Test func accountUnavailableAndCancellationDoNotCreateDevices() async throws {
    let suite = "dev.terrytan.Fommi.noaccount." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: storage)
    model.pairingStore = try TemporaryVault()
    let unsupported = TestExchange(supported: false)
    await model.invitation.start(model: model, addresses: ["10.1.1.1"], loopbackOnly: true, account: unsupported)
    #expect(model.invitation.issue == .accountUnavailable && model.invitation.port == nil)
    await #expect(throws: Problem.accountUnavailable) { try await model.pairUsingAccount(unsupported) }
    let empty = TestExchange()
    let demo = Workspace(demoAt: .now)
    await #expect(throws: Problem.busy) { try await demo.pairUsingAccount(empty) }
    let task = Task { try await model.pairUsingAccount(empty) }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(model.library.computers.isEmpty && model.pins.isEmpty && !model.host.accepting)
}
