import Foundation
import Testing
import Vision
@testable import Fommi

@MainActor
private func launchPartner(_ identity: DeviceIdentity, port: UInt16? = nil, invitation: Bool = false) throws -> (Process, Pipe) {
    let peer = Process()
    let pipe = Pipe()
    let executable = try #require(ProcessInfo.processInfo.environment["FOMMI_TEST_GO"])
    peer.executableURL = URL(fileURLWithPath: executable)
    peer.arguments = ["-test.run=^TestApplePeer$", "-test.timeout=12s"]
    let pin = try identity.credentials().fingerprint.bytes.map { String(format: "%02x", $0) }.joined()
    peer.environment = ["FOMMI_TEST_ROLE": invitation ? "invite" : (port == nil ? "server" : "client"),
                        "FOMMI_TEST_PIN": pin, "FOMMI_TEST_PORT": String(port ?? 0)]
    peer.standardOutput = pipe
    try peer.run()
    return (peer, pipe)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_TEST_GO"] != nil))
func swiftAndWindowsEngineInteroperate() async throws {
    let suite = "dev.terrytan.Fommi.interop." + UUID().uuidString
    let model = Workspace(storage: try #require(UserDefaults(suiteName: suite)))
    defer {
        model.shutdown()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
    model.pairingStore = try TemporaryVault()
    let identity = try await model.pairingStore.identity()
    model.endSetup()
    let (pairHost, qrOutput) = try launchPartner(identity, invitation: true)
    defer { if pairHost.isRunning { pairHost.terminate() } }
    let encoded = try await qrOutput.fileHandleForReading.bytes.lines.first { @Sendable _ in true }
    let fields = (encoded ?? "").split(separator: " ")
    guard fields.count == 2, let codePort = UInt16(fields[0]),
          let image = Data(base64Encoded: String(fields[1])) else { throw Problem.invalidCode }
    let reader = VNDetectBarcodesRequest()
    reader.symbologies = [.qr]
    try VNImageRequestHandler(data: image).perform([reader])
    let code = try #require(reader.results?.first?.payloadStringValue)
    try await model.pair(code) { _, identity in try Link(address: "127.0.0.1", port: codePort, device: identity) }
    try await waitFor { !pairHost.isRunning }
    #expect(pairHost.terminationStatus == 0 && model.library.computers.count == 1)
    let known = try #require(model.library.computers.first)
    #expect(known.kind == .pc && known.name == "Windows 测试" && model.pins[known.id] != nil)
    #expect(model.session.target == nil && model.library.recent.isEmpty)
    print("Windows QR → Apple Vision: one-time TLS pairing, saved host, no session")
    let record = Computer(name: "Go peer", addresses: ["127.0.0.1"], kind: .pc)
    model.saveComputer(record)
    let (server, pipe) = try launchPartner(identity)
    defer { if server.isRunning { server.terminate() } }
    let line = try await pipe.fileHandleForReading.bytes.lines.first { @Sendable _ in true }
    let port = try #require(UInt16(line ?? ""))
    let availability = try await HostAvailability.check("100.64.0.1", expected: nil) { _, device in
        try Link(address: "127.0.0.1", port: port, device: device)
    }
    #expect(availability.control && model.pairing == nil && model.session.key == nil)
    let key = try #require(model.session.begin(record.id, preferences: Picture()))
    model.startViewer(record, token: key, port: port, retryAvailable: false, expectedPeer: availability.peer)
    try await waitFor { model.pairing != nil || model.session.problem != nil }
    let request = try #require(model.pairing, "Handshake \(String(describing: model.session.problem))")
    model.viewer?.confirm(request.id)
    try await waitFor { model.canvas && model.session.canControl }
    #expect(model.session.media.frame?.width == 96 && model.session.media.frame?.height == 54)
    model.session.focus()
    model.viewer?.send(.init(kind: .text, text: "你好"))
    model.applyPicture(Picture(resolution: .hd, rate: .fifteen))
    try await waitFor { model.session.picture.applied?.rate == .fifteen }
    for rate in [Picture.Rate.oneTwenty, .oneFortyFour, .oneSixtyFive] {
        let target = Picture(resolution: .r1920x1200, rate: rate)
        model.applyPicture(target)
        try await waitFor { model.session.picture.applied == target }
        #expect(model.session.media.frame?.width == 96)
    }
    model.disconnect()
    try await waitFor { !server.isRunning }
    #expect(server.terminationStatus == 0)
    print("Swift controller → Go host: JPEG, 15/120/144/165 fps caps, Unicode, disconnect")

    let screen = TestDesktop()
    model.library.roles.host = true
    let host = HostService(model: model, desktop: screen, loopbackOnly: true)
    model.service = host
    host.start()
    try await waitFor { host.port != nil }
    let listeningPort = try #require(host.port)
    let (client, output) = try launchPartner(identity, port: listeningPort)
    defer { if client.isRunning { client.terminate() } }
    try await waitFor { model.incoming != nil || !client.isRunning }
    let incoming = try #require(model.incoming)
    #expect(screen.approvals == 0 && screen.captures == 0)
    print("Availability succeeded in both directions without opening a session")
    host.reply(incoming.id, allowControl: true)
    try await waitFor { !client.isRunning && model.host.guests.isEmpty }
    if client.terminationStatus != 0 {
        let message = try output.fileHandleForReading.readToEnd() ?? Data()
        Issue.record("Go test failed: \(String(decoding: message.prefix(320), as: UTF8.self))")
    }
    #expect(screen.captures >= 4)
    #expect(screen.events.contains { $0.text == "你好" })
    print("Go controller → Swift host: 1280x720 then 960x540, 15/144 fps caps, Unicode, disconnect")
}
