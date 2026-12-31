import Foundation
import Testing
import Vision
@testable import Fommi

@MainActor
private func launchPartner(_ identity: DeviceIdentity, port: UInt16? = nil, invitation: Bool = false,
                           testCode: String? = nil, trust: Bool = false, bridge: Fingerprint? = nil) throws -> (Process, Pipe) {
    let peer = Process()
    let pipe = Pipe()
    let executable = try #require(ProcessInfo.processInfo.environment["FOMMI_TEST_GO"])
    peer.executableURL = URL(fileURLWithPath: executable)
    peer.arguments = ["-test.run=^TestApplePeer$", "-test.timeout=12s"]
    let pin = try identity.credentials().fingerprint.bytes.map { String(format: "%02x", $0) }.joined()
    peer.environment = ["FOMMI_TEST_ROLE": invitation ? "invite" : (port == nil ? "server" : "client"),
                        "FOMMI_TEST_PIN": pin, "FOMMI_TEST_PORT": String(port ?? 0)]
    let input = Pipe()
    if let bridge { peer.environment?["FOMMI_TEST_BRIDGE"] = bridge.bytes.map { String(format: "%02x", $0) }.joined() }
    if testCode != nil {
        peer.environment?["FOMMI_TEST_ROLE"] = port == nil ? "codeHost" : "codeClient"
        if trust { peer.environment?["FOMMI_TEST_TRUST"] = "1" }
        peer.standardInput = input
    }
    peer.standardOutput = pipe
    try peer.run()
    if let testCode {
        try input.fileHandleForWriting.write(contentsOf: Data((testCode + "\n").utf8))
        try input.fileHandleForWriting.close()
    }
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
    model.trustStore = TestTrust()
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
    #expect(request.approvalName == nil && request.requestNumber == nil)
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

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_TEST_GO"] != nil))
func swiftAndWindowsEngineInteroperateThroughRelay() async throws {
    let suite = "Fommi.bridge." + UUID().uuidString
    let client = Workspace(storage: try #require(UserDefaults(suiteName: suite)))
    let hub = Workspace(storage: try #require(UserDefaults(suiteName: suite + ".hub")))
    defer {
        client.shutdown()
        hub.shutdown()
        for name in [suite, suite + ".hub"] { UserDefaults.standard.removePersistentDomain(forName: name) }
    }
    client.pairingStore = try TemporaryVault()
    hub.pairingStore = try TemporaryVault()
    client.endSetup()
    hub.endSetup()
    hub.library.roles.host = true
    let identity = try await client.pairingStore.identity()
    let bridge = try await hub.pairingStore.identity().credentials().fingerprint
    let trust = TestTrust()
    trust.devices = [.init(host: bridge, controller: try identity.credentials().fingerprint)]
    hub.trustStore = trust
    let (server, output) = try launchPartner(identity, bridge: bridge)
    defer { if server.isRunning { server.terminate() } }
    let line = try await output.fileHandleForReading.bytes.lines.first { @Sendable _ in true }
    let port = try #require(UInt16(line ?? ""))
    let availability = try await HostAvailability.check("100.64.0.1", expected: nil) { _, local in
        try Link(address: "127.0.0.1", port: port, device: local)
    }
    let waypoint = Computer(name: "Hub", addresses: ["127.0.0.1"], kind: .mini)
    var pc = Computer(name: "Windows", addresses: ["127.0.0.1"], kind: .pc)
    hub.saveComputer(pc)
    try await hub.pairingStore.remember(availability.peer, for: pc.id)
    hub.relayEnabled = true
    hub.relayTargets[pc.id] = availability.peer
    let screen = TestDesktop()
    let service = HostService(model: hub, desktop: screen, loopbackOnly: true, relayTestPort: port)
    hub.service = service
    service.start()
    try await waitFor { service.port != nil }
    pc.bridge = BridgeRoute(computer: waypoint.id, bridgePin: bridge, destination: availability.peer, automatic: false)
    client.saveComputer(pc)
    client.saveComputer(waypoint)
    try await client.pairingStore.remember(bridge, for: waypoint.id)
    try await client.pairingStore.remember(availability.peer, for: pc.id)
    let token = try #require(client.session.begin(pc.id, preferences: Picture()))
    client.startViewer(pc, token: token, port: try #require(service.port), retryAvailable: false)
    try await waitFor { client.pairing != nil || client.session.problem != nil }
    let prompt = try #require(client.pairing)
    #expect(prompt.host == availability.peer && prompt.controller == trust.devices.first?.controller)
    client.viewer?.confirm(prompt.id)
    try await waitFor { client.canvas && client.session.canControl }
    #expect(client.session.media.frame?.width == 96 && screen.captures == 0)
    client.session.focus()
    #expect(client.viewer?.send(.init(kind: .text, text: "你好")) == true)
    client.applyPicture(Picture(resolution: .hd, rate: .fifteen))
    try await waitFor { client.session.picture.applied?.rate == .fifteen }
    client.disconnect()
    try await waitFor { !server.isRunning }
    #expect(server.terminationStatus == 0 && screen.events.isEmpty)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_TEST_GO"] != nil))
func swiftAndWindowsEngineInteroperateWithSixDigits() async throws {
    for trust in [false, true] { try await interoperateWithCode(trust: trust) }
}

@MainActor private func interoperateWithCode(trust: Bool) async throws {
    let suite = "Fommi.test.interop." + UUID().uuidString
    let model = Workspace(storage: try #require(UserDefaults(suiteName: suite)))
    defer {
        model.shutdown()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }
    model.pairingStore = try TemporaryVault()
    let identity = try await model.pairingStore.identity()
    model.endSetup()
    model.panel = .computer(nil)
    model.trustStore = TestTrust()
    let (server, pipe) = try launchPartner(identity, testCode: "", trust: trust)
    defer { if server.isRunning { server.terminate() } }
    let line = try await pipe.fileHandleForReading.bytes.lines.first { @Sendable _ in true }
    let port = try #require(UInt16(line ?? ""))
    _ = try await HostAvailability.check("100.64.0.1", expected: nil) { _, id in
        try Link(address: "127.0.0.1", port: port, device: id)
    }
    try await model.joinWithCode("001204", address: "127.0.0.1", trust: trust, port: port)
    try await waitFor { model.canvas && model.session.canControl }
    #expect(model.pairing == nil && model.pins.count == 1)
    model.session.focus()
    #expect(model.viewer?.send(.init(kind: .text, text: "你好")) == true)
    model.disconnect()
    try await waitFor { !server.isRunning }
    #expect(server.terminationStatus == 0)

    let desktop = TestDesktop()
    model.library.roles.host = true
    let service = HostService(model: model, desktop: desktop, loopbackOnly: true)
    model.service = service
    service.start()
    try await waitFor { service.port != nil }
    model.panel = .controlCode
    service.openCode()
    let digits = try #require(model.controlCode?.digits)
    let (viewer, _) = try launchPartner(identity, port: service.port, testCode: digits, trust: trust)
    defer { if viewer.isRunning { viewer.terminate() } }
    if trust {
        try await waitFor { model.incoming != nil || !viewer.isRunning }
        let request = try #require(model.incoming)
        #expect(request.requestingTrust && desktop.approvals == 0)
        #expect(request.deviceName == "Studio PC")
        service.reply(request.id, allowControl: true, trust: true)
    }
    try await waitFor { !viewer.isRunning && model.host.guests.isEmpty }
    #expect(model.trustedDevices.count == (trust ? 1 : 0))
    #expect(viewer.terminationStatus == 0 && desktop.approvals == 1 && desktop.captures >= 4)
    #expect(model.incoming == nil && model.controlCode == nil)
    #expect(desktop.events.contains { $0.text == "你好" })
}
