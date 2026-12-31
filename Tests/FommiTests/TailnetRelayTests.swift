import Foundation
import Testing
@testable import Fommi

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_TEST_RELAY"] != nil), arguments: [false, true])
func tailnetRelayKeepsTLSBetweenTheTwoDevices(bridged: Bool) async throws {
    let host = try DeviceIdentity(), client = try DeviceIdentity()
    let listener = try Listener(device: host, loopbackOnly: true)
    var incoming: Link?
    var remote: Fingerprint?
    var failure: Problem?
    defer { incoming?.close(); listener.stop() }
    listener.start { failure = $0 } accept: { connection in
        let link = Link(connection)
        incoming = link
        Task {
            do { remote = try await link.start() }
            catch { failure = .identity }
        }
    }
    try await waitFor { listener.port != nil || failure != nil }
    let port = try #require(listener.port)
    let relay = Process(), output = Pipe(), input = Pipe()
    relay.executableURL = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["FOMMI_TEST_RELAY"]))
    relay.arguments = ["-test.run=^TestRelayToAppleHost$", "-test.timeout=15s"]
    relay.environment = ["FOMMI_TEST_RELAY_PORT": String(port)]
    relay.standardOutput = output
    relay.standardInput = input
    try relay.run()
    defer { if relay.isRunning { relay.terminate() } }
    let line = try await output.fileHandleForReading.bytes.lines.first { @Sendable _ in true }
    let localPort = try #require(UInt16(line ?? ""))
    let channel = try TailnetRelay(port: localPort, ticket: Data(0..<32)).open(client)
    defer { channel.close() }
    let peer = try await channel.start()
    #expect(peer == (try host.credentials().fingerprint))
    try await waitFor { remote != nil || failure != nil }
    #expect(remote == (try client.credentials().fingerprint))
    let accepted = try #require(incoming)
    channel.send(Packet(type: .availability))
    let packet = try await accepted.read()
    #expect(packet.type == .availability)
    accepted.send(Packet(type: .availabilityReply, control: false))
    let reply = try await channel.read()
    #expect(reply.type == .availabilityReply && reply.control == false)
    let server: Link, viewer: Link, destination: DeviceIdentity
    if bridged {
        destination = try DeviceIdentity()
        let target = try Listener(device: destination, loopbackOnly: true)
        defer { target.stop() }
        var sink: Link?
        target.start { failure = $0 } accept: { sink = Link($0) }
        try await waitFor { target.port != nil }
        let onward = try Link(address: "127.0.0.1", port: #require(target.port), device: host)
        let connect = Task { try await onward.start() }
        try await waitFor { sink != nil }
        let endpoint = try #require(sink)
        #expect(try await endpoint.start() == host.credentials().fingerprint)
        #expect(try await connect.value == destination.credentials().fingerprint)
        let circuit = SessionCircuit(accepted)
        try #require(circuit.startMedia(to: onward))
        circuit.join(onward)
        let incoming = Task { try await SessionCircuit(endpoint, video: true).open(device: destination, server: true) }
        let (inner, finalPin) = try await SessionCircuit(channel, video: true).open(device: client, server: false)
        let (other, originalPin) = try await incoming.value
        #expect(finalPin == (try destination.credentials().fingerprint))
        #expect(originalPin == remote)
        server = other
        viewer = inner
    } else {
        destination = host
        server = accepted
        viewer = channel
    }
    let serverLane = VideoLane(), clientLane = VideoLane()
    defer { serverLane.close(); clientLane.close() }
    try serverLane.listen(on: server, device: destination, peer: #require(remote), loopback: true)
    let offer = try await viewer.read()
    try clientLane.dial(on: viewer, device: client, peer: destination.credentials().fingerprint, nonce: #require(offer.laneID))
    try await waitFor { serverLane.ready && clientLane.ready }
    let frame = Data(repeating: 5, count: 2400)
    let burst = try #require(serverLane.transmit(frame))
    let received = await clientLane.read(burst)
    #expect(received == frame)
    if bridged {
        // A missing datagram must not stall or destroy the inner reliable link.
        let missing = BurstHeader(id: burst.id + 1, bytes: frame.count)
        #expect(await clientLane.read(missing, relayFPS: 60) == nil)
        #expect(clientLane.ready && !clientLane.stopped)
        // Deliver the expired burst late, then verify the next frame still arrives.
        let late = try #require(serverLane.transmit(frame))
        #expect(late.id == missing.id)
        let fresh = Data(repeating: 6, count: frame.count)
        let next = try #require(serverLane.transmit(fresh))
        #expect(await clientLane.read(next) == fresh)
        viewer.send(Packet(type: .end))
        #expect(try await server.read().type == .end)
    }
    channel.close()
    try input.fileHandleForWriting.close()
    try await waitFor { !relay.isRunning }
    #expect(relay.terminationStatus == 0)
}
