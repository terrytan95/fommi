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
