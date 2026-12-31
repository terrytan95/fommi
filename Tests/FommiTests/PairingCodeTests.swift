import CoreImage
import Foundation
import Testing
import Vision
@testable import Fommi

@Test func qrCodeRejectsInvalidExpiredAndUnsafeTargets() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let host = try DeviceIdentity().credentials().fingerprint
    let code = try PairingCode(name: "工作电脑", kind: .desktop, addresses: ["192.168.0.9", "100.70.1.2"],
                               host: host, now: now)
    let text = try code.text()
    let parsed = try PairingCode.read(text, now: now)
    #expect(parsed.ticket.count == 32 && parsed.fingerprint == host.bytes && parsed.name == "工作电脑")
    #expect(throws: Problem.invalidCode) { try PairingCode.read(text, now: now.addingTimeInterval(120)) }
    #expect(throws: Problem.invalidCode) { try PairingCode.read(text, now: now.addingTimeInterval(-35)) }
    for value in ["", "https://example.com", "FOMMI1:a", text + "!", String(repeating: "1", count: 1100)] {
        #expect(throws: Problem.invalidCode) { try PairingCode.read(value, now: now) }
    }
    for address in ["host.local", "https://10.0.0.1", "8.8.8.8", "127.0.0.1", "::1", "::ffff:127.0.0.1",
                    "192.168.1.2:22", "169.254.169.254", "172.32.0.1", "100.128.0.1", "fd00::1%en0"] {
        #expect(!PairingCode.local(address))
    }
    #expect(PairingCode.local("fd7a:115c:a1e0::15") && PairingCode.local("172.16.0.10"))
}

@MainActor
@Test func scanRenderedCodeAndPairWithoutAScreen() async throws {
    let suite = "dev.terrytan.Fommi.qr." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let client = Workspace(storage: storage)
    let host = Workspace(storage: storage)
    host.pairingStore = try TemporaryVault()
    client.pairingStore = try TemporaryVault()
    client.endSetup()
    let invite = host.invitation
    host.panel = .pairingCode
    defer { invite.stop() }
    await invite.start(model: host, addresses: ["192.168.1.8"], loopbackOnly: true)
    try await waitFor { invite.code != nil || invite.issue != nil }
    let code = try #require(invite.code)
    let port = try #require(invite.port)
    let qr = try PairingInvite.image(code)
    let canvas = try #require(CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    canvas.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
    canvas.interpolationQuality = .none
    canvas.draw(qr, in: CGRect(x: 40, y: 40, width: 520, height: 520))
    let image = try #require(canvas.makeImage())
    let detection = VNDetectBarcodesRequest()
    detection.symbologies = [.qr]
    try VNImageRequestHandler(cgImage: image).perform([detection])
    let decoded = try #require(detection.results?.first?.payloadStringValue)
    #expect(try decoded == code.text())
    let open = { (_: String, identity: DeviceIdentity) in
        try Link(address: "127.0.0.1", port: port, device: identity)
    }
    let other = try DeviceIdentity().credentials().fingerprint
    let wrong = try PairingCode(name: "Other", kind: .pc, addresses: code.addresses + ["100.64.0.9"], host: other)
    await #expect(throws: Problem.portClosed) {
        try await client.pair(wrong.text()) { address, _ in
            throw address == code.addresses.first ? Problem.portClosed : Problem.unreachable
        }
    }
    var attempts = [String]()
    await #expect(throws: Problem.changedPeer) {
        try await client.pair(wrong.text()) { address, identity in
            attempts.append(address)
            return try open(address, identity)
        }
    }
    #expect(attempts == code.addresses)
    #expect(client.library.computers.isEmpty && client.pins.isEmpty && !invite.redeemed)
    try await client.pair(decoded, open: open)
    #expect(invite.redeemed && invite.code == nil && invite.port == nil)
    var pc = try #require(client.library.computers.first)
    #expect(client.pins[pc.id]?.bytes == code.fingerprint && client.library.recent.isEmpty)
    #expect(client.section == .all && client.selection == pc.id && !client.session.canControl)
    #expect(!client.canvas && client.session.target == nil && client.paths.isEmpty)
    #expect(host.setup == .welcome && !host.library.roles.host && host.host.permissions.isEmpty)
    #expect(host.trustedDevices.isEmpty && host.controlCode == nil)
    #expect(!host.host.accepting && host.host.guests.isEmpty && host.service == nil)
    pc.nickname = "工作室"
    pc.picture = Picture(resolution: .r1920x1200, rate: .oneFortyFour)
    client.library.update(pc.id) { $0.picture = pc.picture }
    client.saveComputer(pc)
    client.search = "工作"
    #expect(client.filtered(client.library.computers).first?.displayName == "工作室")
    let next = PairingInvite()
    defer { next.stop() }
    await next.start(model: host, addresses: ["100.64.0.10"], loopbackOnly: true)
    try await waitFor { next.code != nil }
    let port2 = try #require(next.port)
    let openAgain = { (_: String, identity: DeviceIdentity) in
        try Link(address: "127.0.0.1", port: port2, device: identity)
    }
    await #expect(throws: Problem.self) { try await client.pair(decoded, open: openAgain) }
    #expect(!next.redeemed && client.library.computers.count == 1)
    let replacement = try #require(next.code)
    try await client.pair(replacement.text(), open: openAgain)
    let restored = Workspace(storage: storage)
    #expect(restored.library.computers.count == 1)
    let saved = try #require(restored.library.computer(pc.id))
    #expect(saved.nickname == pc.nickname && saved.picture == pc.picture)
    #expect(saved.addresses == ["100.64.0.10", "192.168.1.8"])
    let demo = Workspace(demoAt: .now)
    await #expect(throws: Problem.busy) { try await demo.pair(decoded) }
    #expect(demo.pins.isEmpty)
}

@MainActor
@Test func dismissingPairingStopsTheListenerAndDiscardsCode() async throws {
    let suite = "dev.terrytan.Fommi.cancel." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = Workspace(storage: defaults)
    host.pairingStore = try TemporaryVault()
    host.panel = .pairingCode
    await host.invitation.start(model: host, addresses: ["10.0.0.1"], loopbackOnly: true)
    try await waitFor { host.invitation.code != nil }
    host.panel = nil
    #expect(host.invitation.code == nil && host.invitation.port == nil)
    host.panel = .pairingCode
    await host.invitation.start(model: host, addresses: ["10.0.0.1"], loopbackOnly: true)
    try await waitFor { host.invitation.code != nil }
    host.shutdown()
    #expect(host.invitation.code == nil && host.invitation.port == nil)
}

@MainActor
@Test func validScanCanFinishWhileAnEarlierCandidateCloses() async throws {
    let suite = "dev.terrytan.Fommi.qr.retry." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let host = Workspace(storage: storage)
    host.pairingStore = try TemporaryVault()
    let invite = host.invitation
    defer { invite.stop() }
    await invite.start(model: host, addresses: ["192.168.1.8"], loopbackOnly: true)
    try await waitFor { invite.code != nil || invite.issue != nil }
    let code = try #require(invite.code)
    let port = try #require(invite.port)
    let preceding = try Link(address: "127.0.0.1", port: port, device: DeviceIdentity())
    defer { preceding.close() }
    _ = try await preceding.start()
    let client = Workspace(storage: storage)
    client.pairingStore = try TemporaryVault()
    try await client.pair(code.text()) { _, identity in
        try Link(address: "127.0.0.1", port: port, device: identity)
    }
    #expect(invite.redeemed && invite.code == nil && client.library.computers.count == 1)
    await #expect(throws: Problem.self) { _ = try await preceding.read() }
}
