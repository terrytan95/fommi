import Foundation
import Testing
@testable import Fommi

@Test func relayAllowsOnlySavedPrivateIPv4Destinations() throws {
    for address in ["127.0.0.1", "169.254.1.2", "192.0.2.3", "100.99.1.5", "::1", "example.test", "172.32.0.1"] {
        #expect(Computer(name: "Test", addresses: [address], kind: .pc).relayLANAddress == nil)
    }
    for address in ["192.168.1.20", "172.16.2.34", "10.22.33.1"] {
        #expect(Computer(name: "Test", addresses: [address], kind: .pc).relayLANAddress == address)
    }
    #expect(throws: Problem.incompatible) { try Packet(type: .relayOpen, ticket: Data([1])).encode() }
    #expect(throws: Problem.incompatible) { try Packet(type: .relayReady, control: true).encode() }
    let ordered = Computer(name: "Host", addresses: ["100.65.0.1", "192.168.1.22"], kind: .pc)
    #expect(ordered.directCandidates == ["192.168.1.22", "100.65.0.1"])
    for reason in [Problem.identity, .changedPeer, .refused, .secureStore, .localNetwork, .cancelled] {
        #expect(!reason.permitsRelayFallback)
    }
}

@MainActor @Test func relayRequiresThreeIdentitiesAndFinalApproval() async throws {
    let names = (0..<3).map { _ in "Fommi.relay." + UUID().uuidString }
    let nodes = try names.map { name in
        let node = Workspace(storage: try #require(UserDefaults(suiteName: name)))
        node.endSetup()
        node.library.roles.host = true
        node.pairingStore = try TemporaryVault()
        return node
    }
    defer {
        for node in nodes { node.shutdown() }
        for name in names { UserDefaults.standard.removePersistentDomain(forName: name) }
    }
    let client = nodes[0], bridge = nodes[1], host = nodes[2]
    let clientPin = try await client.pairingStore.identity().credentials().fingerprint
    let bridgePin = try await bridge.pairingStore.identity().credentials().fingerprint
    let hostPin = try await host.pairingStore.identity().credentials().fingerprint
    let bridgeTrust = TestTrust(), hostTrust = TestTrust()
    bridge.trustStore = bridgeTrust
    host.trustStore = hostTrust
    let screen = TestDesktop(), intermediate = TestDesktop()
    let target = HostService(model: host, desktop: screen, loopbackOnly: true)
    host.service = target
    target.start()
    try await waitFor { target.port != nil }
    let targetPort = try #require(target.port)
    let hub = HostService(model: bridge, desktop: intermediate, loopbackOnly: true, relayTestPort: targetPort)
    bridge.service = hub
    hub.start()
    try await waitFor { hub.port != nil }
    let port = try #require(hub.port)
    let waypoint = Computer(name: "Bridge", addresses: ["127.0.0.1"], kind: .mini)
    var remote = Computer(name: "Destination", addresses: ["127.0.0.1"], kind: .desktop)
    remote.bridge = BridgeRoute(computer: waypoint.id, bridgePin: bridgePin, destination: hostPin, automatic: false)
    client.saveComputer(waypoint)
    client.saveComputer(remote)
    try await client.pairingStore.remember(bridgePin, for: waypoint.id)
    try await client.pairingStore.remember(hostPin, for: remote.id)
    bridge.saveComputer(remote)
    try await bridge.pairingStore.remember(hostPin, for: remote.id)
    await bridge.refreshPins()
    func begin() throws {
        let key = try #require(client.session.begin(remote.id, preferences: Picture()))
        client.startViewer(remote, token: key, port: port)
    }
    func expectRefused() async throws {
        try begin()
        try await waitFor { client.session.target == nil }
        #expect(!client.canvas && screen.captures == 0 && host.incoming == nil)
    }
    try await expectRefused()
    bridge.relayEnabled = true
    bridge.relayTargets[remote.id] = hostPin
    try await expectRefused()
    let trusted = TrustedDevice(host: bridgePin, controller: clientPin)
    bridgeTrust.devices = [trusted]
    try await expectRefused()
    hostTrust.devices = [.init(host: hostPin, controller: bridgePin)]
    try await expectRefused()
    host.acceptRelayed = true
    bridge.relayTargets = [:]
    try await expectRefused()
    bridge.relayTargets[remote.id] = hostPin
    try begin()
    try await waitFor { host.incoming != nil }
    let denied = try #require(host.incoming)
    target.reply(denied.id, allowControl: nil)
    try await waitFor { client.session.target == nil && bridge.relayActivity == nil && host.relayActivity == nil }
    #expect(screen.captures == 0 && !client.canvas && host.host.guests.isEmpty)
    remote.bridge = BridgeRoute(computer: waypoint.id, bridgePin: bridgePin, destination: hostPin, automatic: true)
    // Dialing the hub as if it were the target must stop at the identity mismatch.
    try await expectRefused()
    #expect(client.session.problem == .changedPeer)
    // A different loopback address has no listener. Only that transport failure permits fallback.
    remote.addresses = ["::1"]
    try begin()
    try await waitFor({ (host.incoming != nil && client.pairing != nil) || client.session.problem != nil }, seconds: 12)
    let request = try #require(host.incoming)
    #expect(request.controller == clientPin && request.host == hostPin)
    let confirmation = try #require(client.pairing)
    #expect(confirmation.host == hostPin && confirmation.controller == clientPin)
    #expect(screen.captures == 0 && !client.canvas)
    target.reply(request.id, allowControl: false)
    client.viewer?.confirm(confirmation.id)
    try await waitFor { client.canvas && screen.captures >= 3 }
    #expect(!client.session.canControl && client.viaBridge == waypoint.displayName)
    #expect(intermediate.captures == 0 && intermediate.events.isEmpty && intermediate.approvals == 0)
    let guest = try #require(host.host.guests.first)
    target.stopGuest(guest.id)
    try await waitFor { client.session.target == nil && bridge.relayActivity == nil && host.relayActivity == nil }
    #expect(client.session.problem == .ended && !host.acceptRelayed)
    host.acceptRelayed = true
    try begin()
    try await waitFor { host.incoming != nil && client.pairing != nil }
    target.reply(try #require(host.incoming).id, allowControl: false)
    client.viewer?.confirm(try #require(client.pairing).id)
    try await waitFor { client.canvas }
    bridge.revokeTrust(trusted)
    try await waitFor { client.session.target == nil && host.host.guests.isEmpty }
    #expect(bridge.relayActivity == nil && host.relayActivity == nil)
    hub.stopListening()
    target.stopListening()
    #expect(!bridge.relayEnabled && bridge.relayTargets.isEmpty && !host.acceptRelayed)

    await client.forgetPairing(waypoint.id)
    #expect(client.library.computer(remote.id)?.bridge == nil)
    #expect(client.status(remote).symbol == "lock.shield")
    client.library.update(remote.id) { $0.bridge = remote.bridge }
    await client.forgetPairing(remote.id)
    #expect(client.library.computer(remote.id)?.bridge == nil)
    #expect(client.status(remote).symbol == "questionmark.circle")
    client.library.update(remote.id) { $0.bridge = remote.bridge }
    client.library.computers.removeAll { $0.id == waypoint.id }
    #expect(client.library.computer(remote.id)?.bridge == nil)
}
