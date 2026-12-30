import Foundation
import Testing
@testable import Fommi

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_TEST_RELAY"] != nil))
func tailnetRelayKeepsTLSBetweenTheTwoDevices() async throws {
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
    let serverLane = VideoLane(), clientLane = VideoLane()
    defer { serverLane.close(); clientLane.close() }
    try serverLane.listen(on: accepted, device: host, peer: #require(remote), loopback: true)
    let offer = try await channel.read()
    try clientLane.dial(on: channel, device: client, peer: peer, nonce: #require(offer.laneID))
    try await waitFor { serverLane.ready && clientLane.ready }
    let frame = Data(repeating: 5, count: 2400)
    let burst = try #require(serverLane.transmit(frame))
    let received = await clientLane.read(burst)
    #expect(received == frame)
    channel.close()
    try input.fileHandleForWriting.close()
    try await waitFor { !relay.isRunning }
    #expect(relay.terminationStatus == 0)
}
