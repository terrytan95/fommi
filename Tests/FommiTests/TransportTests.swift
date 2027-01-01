import Foundation
import Network
import Testing
@testable import Fommi

@MainActor
func waitFor(_ condition: () -> Bool, seconds: Int = 5) async throws {
    let end = ContinuousClock.now + .seconds(seconds)
    while !condition() {
        if ContinuousClock.now >= end { throw Problem.timeout }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor @Test func mutualTLSRequiresBothIdentitiesAndPreservesPackets() async throws {
    let host = try DeviceIdentity()
    let client = try DeviceIdentity()
    let expectedHost = try host.credentials().fingerprint
    let expectedClient = try client.credentials().fingerprint
    #expect(expectedHost != expectedClient)
    let listener = try Listener(device: host, loopbackOnly: true)
    defer { listener.stop() }
    var accepted: Link?
    var peer: Fingerprint?
    var issue: Problem?
    listener.start { issue = $0 } accept: { connection in
        let server = Link(connection)
        accepted = server
        Task {
            do { peer = try await server.start() }
            catch { issue = error as? Problem ?? .lost }
        }
    }
    try await waitFor { listener.port != nil || issue != nil }
    let port = try #require(listener.port)
    let link = try Link(address: "127.0.0.1", port: port, device: client)
    defer { link.close(); accepted?.close() }
    let serverID = try await link.start()
    #expect(serverID == expectedHost)
    try await waitFor { peer != nil || issue != nil }
    #expect(peer == expectedClient)
    let hostLink = try #require(accepted)
    listener.stop()
    link.send(Packet(type: .hello))
    let hello = try await hostLink.read()
    #expect(hello.type == .hello)
    let bytes = Data(repeating: 0x3a, count: 250_000)
    hostLink.send(Packet(type: .frame, picture: .init(resolution: .hd, rate: .thirty),
                         size: bytes.count), body: bytes)
    hostLink.send(Packet(type: .end))
    let frame = try await link.read()
    let body = try await link.readImage(frame)
    #expect(body == bytes)
    let final = try await link.read()
    #expect(final.type == .end)
    link.arm(for: .milliseconds(50), problem: .timeout)
    await #expect(throws: Problem.timeout) { _ = try await link.read() }
    #expect(link.closed == .timeout)
}

@Test func rejectsOversizedBodiesAndInvalidInput() throws {
    for json in [#"{"type":"frame","size":-1}"#, #"{"type":"frame","size":4194305}"#,
                 #"{"type":"input","size":1}"#, #"{"type":"frame"}"#,
                 #"{"type":"pull","video":"h264"}"#, #"{"type":"frame","size":4,"video":"h264"}"#,
                 #"{"type":"availability","video":"jpeg"}"#,
                 #"{"type":"frame","size":4,"parameters":{"sequence":"","picture":""}}"#] {
        #expect(throws: Problem.incompatible) { try Packet.parse(Data(json.utf8)) }
    }
    var held = HeldInput()
    func receive(_ event: RemoteInput) -> Bool { held.accept(event) }
    #expect(!receive(RemoteInput(kind: .down, x: 1.2, y: 0, code: 0)))
    #expect(!receive(RemoteInput(kind: .keyDown, code: 222)))
    #expect(!receive(RemoteInput(kind: .keyUp, code: 8)))
    #expect(receive(RemoteInput(kind: .keyDown, code: 227)))
    #expect(receive(RemoteInput(kind: .down, x: 0.5, y: 0.4, code: 0)))
    #expect(held.releases() == [RemoteInput(kind: .up, x: 0.5, y: 0.4, code: 0),
                               RemoteInput(kind: .keyUp, code: 227)])
    #expect(held.releases().isEmpty)
    #expect(RemoteInput(kind: .text, text: "你好").valid)
    #expect(!RemoteInput(kind: .text, text: "\n").valid)
}

@MainActor @Test func routingErrorsDoNotClaimPermissionOrPeerStatus() {
    #expect(Link.classify(.posix(.ECONNREFUSED)) == .portClosed)
    #expect(Link.classify(.posix(.ENETUNREACH)) == .noRoute)
    #expect(Link.classify(.posix(.ETIMEDOUT)) == .unreachable)
    #expect(!Link.classify(.posix(.EACCES)).permitsRelayFallback)
    #expect(!Link.classify(.posix(.EPERM)).permitsRelayFallback)
    #expect(!Link.classify(.posix(.ECANCELED)).permitsRelayFallback)
    #expect(Link.classify(.tls(-9807)) == .identity)
}

@Test func identitiesSurviveAnExactRoundTripAndRejectCorruptMaterial() throws {
    let first = try DeviceIdentity()
    let bytes = try JSONEncoder().encode(first)
    let second = try JSONDecoder().decode(DeviceIdentity.self, from: bytes)
    let original = try first.credentials().fingerprint
    let restored = try second.credentials().fingerprint
    #expect(original == restored)
    let other = try DeviceIdentity().credentials().fingerprint
    #expect(original != other)
    let corrupt = try JSONDecoder().decode(DeviceIdentity.self, from: Data(#"{"certificate":"AA==","key":"AA=="}"#.utf8))
    #expect(throws: Problem.identity) { _ = try corrupt.credentials() }
}

@MainActor @Test func deviceExpiryAndTicketBoundaries() throws {
    let identity = try DeviceIdentity()
    #expect(!identity.expiresSoon())
    #expect(identity.expiresSoon(at: Date().addingTimeInterval((5 * 365 - 25) * 86400)))
    let ticket = Data(repeating: 7, count: 32)
    #expect(PairingInvite.sameTicket(ticket, ticket))
    #expect(!PairingInvite.sameTicket(ticket.dropLast(), ticket))
    #expect(!PairingInvite.sameTicket(nil, ticket))
    #expect(!PairingInvite.sameTicket(ticket.dropLast() + Data([8]), ticket))
}

@MainActor @Test func handshakeSlotsReserveCapacityForAnotherSource() {
    let first = NWEndpoint.hostPort(host: "192.0.2.1", port: 101)
    let second = NWEndpoint.hostPort(host: "192.0.2.1", port: 102)
    let other = NWEndpoint.hostPort(host: "192.0.2.2", port: 103)
    #expect(HostService.admits(second, pending: [first]))
    #expect(!HostService.admits(first, pending: [first, second]))
    #expect(HostService.admits(other, pending: [first, second]))
    #expect(!HostService.admits(other, pending: [first, second, other]))
}

@MainActor @Test(arguments: [Data([0, 0]), Data([0, 0, 0, 0]), Data([255, 255, 255, 255]), Data([0, 0, 0, 8, 123])])
func malformedFrameClosesOrRejects(_ bytes: Data) async throws {
    let listener = try Listener(device: DeviceIdentity(), loopbackOnly: true)
    var server: Link?
    var ready = false
    var failure: Problem?
    defer { listener.stop(); server?.close() }
    listener.start { failure = $0 } accept: { connection in
        let link = Link(connection)
        server = link
        Task {
            do { _ = try await link.start(); ready = true }
            catch { failure = .lost }
        }
    }
    try await waitFor { listener.port != nil || failure != nil }
    let client = try Link(address: "127.0.0.1", port: #require(listener.port), device: DeviceIdentity())
    defer { client.close() }
    _ = try await client.start()
    try await waitFor { ready || failure != nil }
    let link = try #require(server)
    link.arm(for: .seconds(2))
    client.connection.send(content: bytes, completion: .contentProcessed { _ in
        if bytes.count != 4 { Task { @MainActor in client.close() } }
    })
    do {
        _ = try await link.read()
        Issue.record("Accepted malformed frame")
    } catch let problem as Problem {
        if bytes.count == 4 { #expect(problem == .incompatible) }
        else { #expect(problem == .lost || problem == .ended) }
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func restrictedListenerRequiresTailnetAndReleasesPort() async throws {
    let device = try DeviceIdentity()
    #expect(throws: Problem.cannotListen) { try Listener(device: device, localAddress: "192.0.2.1") }
    let original = try Listener(device: device, loopbackOnly: true)
    original.start { _ in } accept: { $0.cancel() }
    try await waitFor { original.port != nil }
    let port = try #require(original.port)
    let duplicate = try Listener(device: device, loopbackOnly: true, port: port)
    duplicate.start { _ in } accept: { $0.cancel() }
    try await waitFor { duplicate.stopped }
    await duplicate.waitForStop()
    original.stop()
    let concurrentWait = Task { await original.waitForStop() }
    await original.waitForStop()
    await concurrentWait.value
    let unused = try Listener(device: device, loopbackOnly: true)
    unused.stop()
    await unused.waitForStop()
    let replacement = try Listener(device: device, loopbackOnly: true, port: port)
    defer { replacement.stop() }
    replacement.start { _ in } accept: { $0.cancel() }
    try await waitFor { replacement.port != nil }
    #expect(replacement.port == port)
}
