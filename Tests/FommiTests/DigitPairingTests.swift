import Foundation
import Network
import Testing
@testable import Fommi

@MainActor @Test func sixDigitsCannotResumeAnExpiredGrantBeforeTheTimerRuns() throws {
    let device = try DeviceIdentity()
    let channel = try Link(address: "127.0.0.1", port: Packet.port, device: device)
    defer { channel.close() }
    channel.arm(for: .seconds(65))
    try channel.checkDeadline()
    #expect(throws: Problem.timeout) { try channel.checkDeadline(at: .now + .seconds(66)) }
}

@MainActor @Test func sixDigitsPreferIPv4AndRetryOnlyRouteErrors() async throws {
    let device = try DeviceIdentity()
    for failure in [Problem.noRoute, .identity, .changedPeer, .localNetwork, .cancelled, .invalidCode] {
        var attempts: [NWProtocolIP.Options.Version] = []
        do {
            _ = try await PairDigits.dialNearby(device) { parameters in
                let ip = try #require(parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)
                attempts.append(ip.version)
                throw failure
            }
            Issue.record("Unexpected connection")
        } catch let issue as Problem { #expect(issue == failure) }
        let expected: [NWProtocolIP.Options.Version] = failure == .noRoute ? [.v4, .v6] : [.v4]
        #expect(attempts == expected)
    }
}

@Test func sixDigitsDiscoveryAndWireRequireSpecificInputs() throws {
    let selected = NWEndpoint.service(name: "Studio", type: PairDigits.service, domain: "local.", interface: nil)
    #expect(selected.codeName == "Studio")
    #expect(NWEndpoint.service(name: "   ", type: PairDigits.service, domain: "local.", interface: nil).codeName == nil)
    #expect(NWEndpoint.service(name: "Other", type: "_http._tcp", domain: "local.", interface: nil).codeName == nil)
    #expect(NWEndpoint.service(name: "Studio", type: PairDigits.service, domain: "example.org.", interface: nil).codeName == nil)
    #expect(NWEndpoint.service(name: "Bad\nname", type: PairDigits.service, domain: "local.", interface: nil).codeName == nil)
    for kind in [Packet.Kind.codeStart, .codeReply, .codeProof] {
        for bad in [Packet(type: kind), Packet(type: kind, control: true, ticket: Data([0])),
                    Packet(type: kind, ticket: Data(repeating: 0, count: 1025))] {
            #expect(throws: Problem.incompatible) { _ = try bad.encode() }
        }
    }
}

@Test func sixDigitsPreserveLeadingZerosAndExpire() throws {
    #expect(PairDigits.normalized("001 234") == "001234")
    #expect(PairDigits.normalized("12-34-56") == "123456")
    for invalid in ["", "12345", "1234567", "+12345", "９９９９９９", "42a123"] {
        #expect(!PairDigits.valid(invalid))
    }
    let start = ContinuousClock.now
    var code = ControlCode(now: start)
    #expect(PairDigits.valid(code.digits))
    let previous = code.digits
    let initial = code.reserve(at: start)
    let lease = try #require(initial)
    #expect(code.reserve(at: start) == nil)
    #expect(code.current(lease, at: start + .seconds(59)))
    #expect(!code.current(lease, at: start + .seconds(60)))
    let rotated = code.rotate(at: start + .seconds(60))
    #expect(rotated)
    #expect(!code.current(lease, at: start + .seconds(61)) && code.digits != previous)
    for _ in 0..<4 {
        let next = code.reserve(at: start + .seconds(61))
        if code.exhausted {
            var pending = code
            let stillChecking = pending.rotate(at: start + .seconds(62))
            let expired = pending.rotate(at: start + .seconds(120))
            #expect(stillChecking && !expired && pending.exhausted)
        }
        code.release(try #require(next))
    }
    #expect(code.reserve(at: start + .seconds(62)) == nil)
    #expect(code.exhausted)
    let renewed = code.rotate(at: start + .seconds(120))
    #expect(!renewed)
    var untouched = ControlCode(now: start)
    let active = untouched.rotate(at: start + .seconds(300))
    #expect(!active)
}

@MainActor @Test func sixDigitsAuthorizeOneLiveControlSession() async throws {
    let suite = "Fommi.test.code." + UUID().uuidString
    let host = Workspace(storage: try #require(UserDefaults(suiteName: suite + ".host")))
    let client = Workspace(storage: try #require(UserDefaults(suiteName: suite + ".viewer")))
    defer {
        client.shutdown()
        host.shutdown()
        for suffix in [".host", ".viewer"] { UserDefaults.standard.removePersistentDomain(forName: suite + suffix) }
    }
    host.trustStore = TestTrust()
    host.pairingStore = try TemporaryVault()
    client.pairingStore = try TemporaryVault()
    client.endSetup()
    host.endSetup()
    host.library.roles.host = true
    let desktop = TestDesktop()
    let service = HostService(model: host, desktop: desktop, loopbackOnly: true)
    host.service = service
    service.start()
    try await waitFor { service.port != nil }
    let port = try #require(service.port)
    host.panel = .controlCode
    client.panel = .computer(nil)
    desktop.inputAllowed = false
    service.openCode()
    #expect(host.controlCode == nil)
    desktop.inputAllowed = true
    service.openCode()
    for _ in 0..<5 {
        let lease = host.controlCode?.reserve(at: .now)
        host.controlCode?.release(try #require(lease))
    }
    service.refreshCode(at: .now)
    #expect(host.codeExhausted && host.controlCode == nil)
    service.openCode()
    #expect(!host.codeExhausted && host.controlCode?.attempts == 0)
    let unused = try #require(host.controlCode?.digits)
    host.panel = nil
    #expect(host.controlCode == nil)
    await #expect(throws: Problem.invalidCode) {
        try await client.joinWithCode(unused, address: "127.0.0.1", port: port)
    }
    host.panel = .controlCode
    service.openCode()
    // Withdrawal after the challenge, before the proof, must still revoke it.
    let withdrawn = try #require(host.controlCode?.digits)
    let local = try await client.pairingStore.identity()
    let transport = try Link(address: "127.0.0.1", port: port, device: local)
    defer { transport.close() }
    let peer = try await transport.start()
    let comparison = Comparison(host: peer, controller: try local.credentials().fingerprint)
    let exchange = CodeExchange()
    let start = try await exchange.begin(withdrawn, peers: comparison)
    transport.send(Packet(type: .codeStart, ticket: start))
    let reply = try await transport.read()
    let proof = try await exchange.finish(try #require(reply.ticket))
    host.panel = nil
    host.panel = .controlCode
    service.openCode()
    transport.send(Packet(type: .codeProof, ticket: proof))
    let denied = try await transport.read()
    #expect(denied.type == .denied && desktop.approvals == 0 && host.controlCode?.attempts == 0)

    let good = try #require(host.controlCode?.digits)
    desktop.supportsTrust = false
    await #expect(throws: Problem.invalidCode) {
        try await client.joinWithCode(good, address: "127.0.0.1", trust: true, port: port)
    }
    #expect(host.incoming == nil && desktop.approvals == 0 && host.controlCode?.attempts == 0)
    let wrong = good == "000000" ? "000001" : "000000"
    await #expect(throws: Problem.invalidCode) {
        try await client.joinWithCode(wrong, address: "127.0.0.1", port: port)
    }
    #expect(client.library.computers.isEmpty && client.pins.isEmpty && host.incoming == nil)
    #expect(try await client.pairingStore.pins().isEmpty)
    #expect(desktop.approvals == 0 && desktop.captures == 0)
    try await waitFor { host.controlCode?.attempts == 1 && host.controlCode?.checking == false }
    let remembered = Computer(name: "My Studio", addresses: ["127.0.0.1"], kind: .mini, nickname: "Work")
    client.saveComputer(remembered)
    client.panel = .computer(nil)
    let other = try DeviceIdentity().credentials().fingerprint
    try await client.pairingStore.remember(other, for: remembered.id)
    await #expect(throws: Problem.changedPeer) {
        try await client.joinWithCode(good, address: "127.0.0.1", port: port)
    }
    #expect(try await client.pairingStore.pins()[remembered.id] == other)
    try await client.pairingStore.forget(remembered.id)
    try await client.joinWithCode(good, address: "127.0.0.1", port: port)
    try await waitFor { client.canvas && client.session.canControl }
    #expect(host.incoming == nil && client.pairing == nil && host.controlCode == nil)
    #expect(host.panel == nil && desktop.approvals == 1 && desktop.captures > 0)
    let computer = try #require(client.library.computers.first)
    #expect(computer.nickname == "Work" && computer.id == remembered.id && client.library.computers.count == 1)
    #expect(client.pins[computer.id] != nil && client.library.recent.count == 1)
    client.session.focus()
    #expect(client.viewer?.send(.init(kind: .text, text: "Hello")) == true)
    try await waitFor { desktop.events.contains { $0.text == "Hello" } }
    client.disconnect()
    try await waitFor { host.host.guests.isEmpty }
    client.panel = .computer(nil)
    await #expect(throws: Problem.invalidCode) {
        try await client.joinWithCode(good, address: "127.0.0.1", port: port)
    }
    client.panel = nil
    let key = try #require(client.session.begin(computer.id, preferences: Picture()))
    client.startViewer(computer, token: key, port: port)
    try await waitFor { client.pairing != nil && host.incoming != nil }
    #expect(desktop.approvals == 1 && !client.canvas)
    service.reply(try #require(host.incoming?.id), allowControl: nil)
    try await waitFor { client.session.target == nil }
    #expect(client.session.problem == .refused)
}

@MainActor final class TestTrust: HostTrustStore {
    var devices: [TrustedDevice] = []
    var failReads = false
    var failWrites = false
    func readTrust() throws -> [TrustedDevice] {
        if failReads { throw Problem.secureStore }
        return devices
    }
    func writeTrust(_ devices: [TrustedDevice]) throws {
        if failWrites { throw Problem.secureStore }
        self.devices = devices
    }
}

@MainActor @Test func trustCodeNeedsLocalConsentAndRevocationStopsControl() async throws {
    let suite = "Fommi.test.trust." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let client = Workspace(storage: defaults)
    let hostStorage = try #require(UserDefaults(suiteName: suite + ".host"))
    hostStorage.set("local:net1:2", forKey: "Fommi.tailnet.binding.v1")
    let host = Workspace(storage: hostStorage)
    let store = TestTrust()
    let desktop = TestDesktop()
    host.trustStore = store
    host.pairingStore = try TemporaryVault()
    client.pairingStore = try TemporaryVault()
    defer {
        client.shutdown()
        host.shutdown()
        defaults.removePersistentDomain(forName: suite)
        defaults.removePersistentDomain(forName: suite + ".host")
    }
    client.endSetup()
    host.endSetup()
    host.library.roles.host = true
    host.updateDisplays([HostDisplay(id: 1, name: "Main", isMain: true, bounds: .zero, pixels: .zero,
                                     rotation: 0, modeID: 1, serial: 1)], singleScreen: true)
    host.host.permissions[.screen] = .available
    #expect(host.accountListenerBinding != nil)
    let service = HostService(model: host, desktop: desktop, loopbackOnly: true) { _, _ in
        Issue.record("A code request must never use Tailscale account access")
        return true
    }
    host.service = service
    service.start()
    try await waitFor { service.port != nil }
    let port = try #require(service.port)
    @MainActor final class Unlock { var allowed = true }
    let unlock = Unlock()
    let lock = AppLock(read: { true }, write: { _ in }, authenticate: { _ in
        if !unlock.allowed { throw AppLock.Issue.cancelled }
    })
    let controller = ControllerStore(model: client, appLock: lock)
    let scene = UUID()
    controller.update(scene, phase: .active)
    await lock.operation?.value
    for mode in ["cancel", "decline", "ordinaryApproval", "writeFailure", "approve"] {
        host.panel = .controlCode
        service.openCode()
        let digits = try #require(host.controlCode?.digits)
        client.panel = .computer(nil)
        client.submitCode(digits, address: "127.0.0.1", nearby: nil, trust: true, port: port)
        let task = try #require(client.codeAttempt?.result)
        defer { task.cancel() }
        try await waitFor { host.incoming != nil && client.trustChallenge != nil }
        let request = try #require(host.incoming)
        #expect(request.requestingTrust && request.controller == client.trustChallenge?.controller)
        #expect(request.deviceName == PairDigits.localDeviceName)
        #expect(request.deviceName == client.trustChallenge?.deviceName)
        #expect(host.controlCode == nil && desktop.approvals == 0 && desktop.captures == 0)
        service.reply(UUID(), allowControl: true, trust: true)
        #expect(store.devices.isEmpty)
        store.failWrites = mode == "writeFailure"
        if mode == "cancel" {
            client.panel = nil
            await #expect(throws: (any Error).self) { try await task.value }
            try await waitFor { host.incoming == nil }
            #expect(task.isCancelled && client.codeAttempt == nil && client.pins.isEmpty)
            continue
        }
        if mode == "decline" || mode == "approve" {
            controller.update(scene, phase: .inactive)
            controller.update(scene, phase: .background)
            #expect(client.panel == .computer(nil))
            #expect(controller.inputOwner == nil)
            #expect(client.codeAttempt?.result == task && client.accessLocked)
            if mode == "decline" {
                controller.update(scene, phase: .active)
                await lock.operation?.value
                #expect(host.incoming?.id == request.id)
            }
        }
        service.reply(request.id, allowControl: mode == "decline" ? nil : true, trust: mode != "ordinaryApproval")
        if mode == "approve" {
            try await waitFor { client.holdingCodeGrant }
            #expect(client.pins.isEmpty && client.session.target == nil && desktop.captures == 0)
            unlock.allowed = false
            controller.update(scene, phase: .active)
            await lock.operation?.value
            #expect(client.accessLocked && client.holdingCodeGrant && client.session.target == nil)
            unlock.allowed = true
            lock.unlock()
            try await task.value
            #expect(client.codeAttempt == nil && !client.holdingCodeGrant)
        } else {
            await #expect(throws: Problem.refused) { try await task.value }
            #expect(store.devices.isEmpty && desktop.approvals == 0 && client.pins.isEmpty)
            client.panel = nil
        }
    }
    try await waitFor { client.canvas && client.session.canControl }
    let saved = try #require(store.devices.first)
    #expect(saved.name == PairDigits.localDeviceName)
    let record = try #require(client.library.computers.first)
    #expect(client.pins[record.id] == saved.host)
    client.disconnect()
    try await waitFor { host.host.guests.isEmpty }
    service.shutdown()
    host.trustedDevices = []
    let restarted = HostService(model: host, desktop: desktop, loopbackOnly: true)
    host.service = restarted
    restarted.start()
    try await waitFor { restarted.port != nil }
    let next = try #require(restarted.port)
    func reconnect() throws {
        let key = try #require(client.session.begin(record.id, preferences: Picture()))
        client.startViewer(record, token: key, port: next)
    }
    let other = try DeviceIdentity().credentials().fingerprint
    for invalid in [TrustedDevice(host: other, controller: saved.controller),
                    TrustedDevice(host: saved.host, controller: other)] {
        store.devices = [invalid]
        try reconnect()
        try await waitFor { client.canvas || (host.incoming != nil && client.pairing != nil) }
        try #require(!client.canvas && desktop.approvals == 1, "Both trust fingerprints must match")
        restarted.reply(try #require(host.incoming?.id), allowControl: nil)
        try await waitFor { client.session.target == nil }
    }
    store.devices = [saved]
    try reconnect()
    try await waitFor { client.canvas && client.session.canControl }
    #expect(host.incoming == nil && client.pairing == nil && desktop.approvals == 2)
    host.revokeTrust(saved)
    try await waitFor { client.session.target == nil && host.host.guests.isEmpty }
    #expect(store.devices.isEmpty && client.pins[record.id] == saved.host)
    try reconnect()
    try await waitFor { host.incoming != nil && client.pairing != nil }
    #expect(!client.canvas && desktop.approvals == 2)
    restarted.reply(try #require(host.incoming?.id), allowControl: nil)
    try await waitFor { client.session.target == nil }
    store.devices = [saved]
    store.failReads = true
    host.revokeTrust(nil)
    #expect(host.trustReadFailed && host.trustedDevices.isEmpty && store.devices == [saved])
    #expect(host.hostIssue == .secureStore && !host.host.accepting)
    store.failReads = false
    #expect(host.refreshTrust() && !host.trustReadFailed && host.hostIssue == nil)
    #expect(host.trustedDevices == [saved])
    store.failWrites = true
    host.revokeTrust(saved)
    #expect(host.hostIssue == .secureStore && !host.host.accepting && store.devices == [saved])
    store.failWrites = false
    host.revokeTrust(nil)
    #expect(store.devices.isEmpty)
}

@Test func trustedDeviceNamesStayInTheirProtocolScope() throws {
    let proof = Data([0x01])
    let name = "Studio 的 Mac mini"
    let valid = Packet(type: .codeProof, ticket: proof, deviceName: name)
    let encoded = try valid.encode()
    #expect(try Packet.parse(Data(encoded.dropFirst(4))).deviceName == name)
    let contribution = Data(repeating: 1, count: 32)
    let hello = try Packet(type: .hello, requestName: name, requestCommitment: contribution).encode()
    #expect(try Packet.parse(Data(hello.dropFirst(4))).requestName == name)
    for value in ["", " ", "A\nB", "a\u{202E}b", "a\u{2028}b", "a\0b", String(repeating: "家", count: 33)] {
        #expect(!PairDigits.validName(value))
        let packet = Packet(type: .codeProof, ticket: proof, deviceName: value)
        #expect(throws: Problem.incompatible) { _ = try packet.encode() }
        #expect(throws: Problem.incompatible) { _ = try Packet(type: .hello, requestName: value, requestCommitment: contribution).encode() }
    }
    for packet in [Packet(type: .codeReply, ticket: proof, acceptsDeviceName: true),
                   Packet(type: .hello, deviceName: name), Packet(type: .grant, deviceName: name),
                   Packet(type: .availability, requestName: name, requestCommitment: contribution),
                   Packet(type: .offer, requestName: name, requestCommitment: contribution),
                   Packet(type: .hello, requestName: name), Packet(type: .hello, requestCommitment: contribution),
                   Packet(type: .hello, requestName: name, requestCommitment: proof),
                   Packet(type: .offer, trust: true, requestChallenge: contribution),
                   Packet(type: .offer, requestChallenge: proof), Packet(type: .hello, requestChallenge: contribution),
                   Packet(type: .requestReveal), Packet(type: .requestReveal, requestNonce: proof),
                   Packet(type: .grant, requestNonce: contribution)] {
        #expect(throws: Problem.incompatible) { _ = try packet.encode() }
    }
}
