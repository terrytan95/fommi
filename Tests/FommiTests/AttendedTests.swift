import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Fommi

actor TemporaryVault: PairingStore {
    let device: DeviceIdentity
    var saved = [UUID: Fingerprint]()
    init() throws { device = try DeviceIdentity() }
    func identity() -> DeviceIdentity { device }
    func pins() -> [UUID: Fingerprint] { saved }
    func remember(_ peer: Fingerprint, for device: UUID) { saved[device] = peer }
    func forget(_ device: UUID) { saved[device] = nil }
}

@MainActor
final class TestDesktop: HostDesktop {
    var cursorPosition: CursorPosition?
    var screenAllowed = true
    var inputAllowed = true
    var choices = PictureCapabilities.jpeg
    var frameSource: ((Fommi.Picture, Packet.Video?) async throws -> EncodedFrame)?
    var resets = 0
    func restartVideo() { resets += 1 }
    var captures = 0
    var stall = false
    var approvals = 0
    var options: [DesktopOptions] = []
    var editing = false
    var events = [RemoteInput]()
    var clipboard: [String] = []
    var clipboardBusy = false
    func writeClipboard(_ text: String) -> Bool {
        guard !clipboardBusy else { return false }
        clipboard.append(text)
        return true
    }
    var held = HeldInput()

    func begin() { approvals += 1 }
    func updateControls(_ value: DesktopOptions) -> Bool? {
        options.append(value)
        return value.keyboardForText ? editing : nil
    }
    func capture(_ settings: Fommi.Picture, video: Packet.Video?) async throws -> EncodedFrame {
        captures += 1
        if stall { try await Task.sleep(for: .seconds(8)) }
        if let frameSource { return try await frameSource(settings, video) }
        return try await jpeg(settings)
    }
    func jpeg(_ settings: Fommi.Picture) async throws -> EncodedFrame {
        let box = settings.resolution.box
        guard let surface = CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Problem.capture }
        surface.setFillColor(red: 0.3, green: 0.8, blue: 0.6, alpha: 1)
        surface.fill(CGRect(origin: .zero, size: box))
        let image = try #require(surface.makeImage())
        return try await EncodedFrame(bytes: FrameCodec.encode(image))
    }
    func inject(_ event: RemoteInput) { if held.accept(event) { events.append(event) } }
    func release() { events.append(contentsOf: held.releases()) }
    func finish() { release() }
}

@MainActor
private final class LocalPair {
    let host: Workspace
    let client: Workspace
    let screen = TestDesktop()
    let service: HostService
    var record = Computer(name: "Local test", addresses: ["127.0.0.1"], kind: .desktop)
    private let suite = "dev.terrytan.Fommi.integration." + UUID().uuidString

    init(snapshotFolder: URL? = nil) throws {
        host = Workspace(storage: try #require(UserDefaults(suiteName: suite + ".host")))
        client = Workspace(storage: try #require(UserDefaults(suiteName: suite + ".client")), snapshotFolder: snapshotFolder)
        host.pairingStore = try TemporaryVault()
        host.trustStore = TestTrust()
        client.pairingStore = try TemporaryVault()
        client.trustStore = TestTrust()
        host.library.roles.host = true
        service = HostService(model: host, desktop: screen, loopbackOnly: true)
        host.service = service
        client.endSetup()
        client.saveComputer(record)
    }

    func finish() {
        client.shutdown()
        host.shutdown()
        for suffix in [".client", ".host"] {
            UserDefaults.standard.removePersistentDomain(forName: suite + suffix)
        }
    }

    func start() async throws {
        service.start()
        try await waitFor { self.service.port != nil || self.host.hostIssue != nil }
        let port = try #require(service.port)
        let key = try #require(client.session.begin(record.id, preferences: Picture()))
        client.startViewer(record, token: key, port: port)
        try await waitFor { (self.client.pairing != nil && self.host.incoming != nil) || self.client.session.problem != nil }
    }

    func grant(control: Bool) async throws {
        let request = try #require(host.incoming)
        let verification = try #require(client.pairing)
        #expect(request.host == verification.host && request.controller == verification.controller)
        service.reply(request.id, allowControl: control)
        #expect(host.host.guests.first?.name == PairDigits.localDeviceName)
        #expect(screen.captures == 0 && !client.canvas)
        client.viewer?.confirm(verification.id)
        try await waitFor { self.client.canvas || self.client.session.problem != nil }
        #expect(client.canvas && client.session.canControl == control)
    }
}

@MainActor @Test func snapshotOnlyAfterVerifiedPictureAndRemovedOnForget() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let pair = try LocalPair(snapshotFolder: folder)
    defer { pair.finish(); try? FileManager.default.removeItem(at: folder) }
    let client = pair.client, snapshots = client.snapshots
    #expect(!snapshots.enabled)
    snapshots.setEnabled(true)
    try await pair.start()
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    try await pair.grant(control: false)
    let id = pair.record.id
    try await waitFor { snapshots.revisions[id] != nil || snapshots.failed }
    let revision = try #require(snapshots.revisions[id])
    let date = try #require(client.library.computer(id)?.lastUsed)
    let peer = try #require(client.pins[id])
    let key = SessionSnapshots.Key(device: id, peer: peer.bytes, connected: date)
    try await waitFor { pair.screen.captures >= 4 }
    client.disconnect()
    #expect(snapshots.revisions[id] == revision)
    let image = try #require(await snapshots.load(key))
    #expect(image.width <= 384 && image.height <= 384)
    #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    #expect(await snapshots.load(.init(device: id, peer: Data(), connected: date)) == nil)
    await client.forgetPairing(id)
    #expect(await snapshots.load(key) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
}

@MainActor @Test func snapshotReplacesOneFrameAndHonorsOptOut() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "Fommi.snapshots." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
    let demo = Workspace(demoAt: .now)
    demo.snapshots.setEnabled(true)
    #expect(!demo.snapshots.enabled)
    let model = Workspace(storage: defaults, snapshotFolder: folder)
    let snapshots = model.snapshots
    let computer = Computer(name: "Test", addresses: ["localhost"], kind: .desktop)
    model.saveComputer(computer)
    let frame = DisplayFrame(try #require(DemoDesktop.render(for: computer, resolution: .hd)))
    let first = SessionSnapshots.Key(device: computer.id, peer: Data([1]), connected: .now)
    snapshots.save(frame, for: first)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    snapshots.setEnabled(true)
    snapshots.save(frame, for: first)
    try await waitFor { snapshots.revisions[computer.id] != nil }
    let old = snapshots.revisions[computer.id]
    let second = SessionSnapshots.Key(device: computer.id, peer: first.peer, connected: first.connected.addingTimeInterval(1))
    model.library.update(computer.id) { $0.lastUsed = second.connected }
    snapshots.save(frame, for: second)
    try await waitFor { snapshots.revisions[computer.id] != old }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
    let restored = Workspace(storage: defaults, snapshotFolder: folder)
    #expect(restored.snapshots.enabled)
    #expect(restored.library.computer(computer.id)?.lastUsed == second.connected)
    #expect(await restored.snapshots.load(first) == nil)
    #expect(await restored.snapshots.load(second) != nil)
    model.library.clearRecents()
    #expect(await snapshots.load(second) == nil)
    snapshots.save(frame, for: second)
    snapshots.setEnabled(false)
    #expect(!SessionSnapshots(storage: defaults, folder: folder).enabled)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
}

@MainActor @Test func tailnetAvailabilityNeverBecomesAnApproval() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let port = try #require(pair.service.port)
    let peer = try await pair.host.pairingStore.identity().credentials().fingerprint
    let open: (String, DeviceIdentity) throws -> Fommi.Link = { _, identity in
        try Fommi.Link(address: "127.0.0.1", port: port, device: identity)
    }
    for control in [false, true] {
        pair.screen.inputAllowed = control
        let answer = try await HostAvailability.check("100.64.0.2", expected: peer, open: open)
        #expect(answer.peer == peer && answer.control == control)
        #expect(pair.screen.approvals == 0 && pair.screen.captures == 0 && pair.screen.events.isEmpty)
        #expect(pair.host.incoming == nil && pair.host.host.guests.isEmpty && pair.host.host.accepting)
        #expect(pair.client.session.key == nil && pair.client.viewer == nil)
    }
    let wrong = try DeviceIdentity().credentials().fingerprint
    do {
        _ = try await HostAvailability.check("100.64.0.2", expected: wrong, open: open)
        Issue.record("Changed identity returned availability")
    } catch { #expect(error as? Problem == .changedPeer) }
    let token = try #require(pair.client.session.begin(pair.record.id, preferences: Picture()))
    pair.client.startViewer(pair.record, token: token, port: port, retryAvailable: false, expectedPeer: wrong)
    try await waitFor { pair.client.session.problem != nil }
    #expect(pair.client.session.problem == .changedPeer && pair.host.incoming == nil)
    let second = try #require(pair.client.session.begin(pair.record.id, preferences: Picture()))
    pair.client.startViewer(pair.record, token: second, port: port, expectedPeer: peer)
    try await waitFor { pair.client.pairing != nil && pair.host.incoming != nil }
    let approval = try #require(pair.host.incoming?.id)
    do {
        _ = try await HostAvailability.check("100.64.0.2", expected: peer, open: open)
        Issue.record("Availability interrupted a pending approval")
    } catch { #expect(pair.host.incoming?.id == approval) }
    try await pair.grant(control: false)
    #expect(pair.screen.approvals == 1 && !pair.client.session.canControl)
}

@MainActor @Test func controlOptionsRequireConsentAndAnOpenCanvas() async throws {
    for control in [false, true] {
        let pair = try LocalPair()
        defer { pair.finish() }
        pair.client.controls.fillWindows = true
        pair.client.controls.keyboardForText = true
        pair.screen.editing = true
        try await pair.start()
        #expect(pair.screen.options.isEmpty)
        try await pair.grant(control: control)
        try await waitFor { pair.screen.captures >= 4 }
        if !control {
            #expect(pair.screen.options.isEmpty && !pair.client.session.editingText)
            #expect(!pair.client.sendControlKeys(RemoteInput.chord(41)))
            #expect(pair.screen.events.isEmpty)
            continue
        }
        try await waitFor { pair.client.session.editingText }
        #expect(pair.screen.options.last == DesktopOptions(keyboardForText: true, fillWindows: true))
        pair.screen.editing = false
        try await waitFor { !pair.client.session.editingText }
        #expect(!pair.client.sendControlKeys([.init(kind: .text, text: "")] + RemoteInput.chord(41)))
        #expect(pair.client.sendControlKeys(RemoteInput.chord(41)))
        try await waitFor { pair.screen.events.count == 2 }
        #expect(pair.screen.events == RemoteInput.chord(41))
        pair.client.navigate(.all)
        #expect(!pair.client.sendControlKeys(RemoteInput.chord(41)))
        let before = pair.screen.captures
        try await waitFor { pair.screen.captures > before + 2 }
        let count = pair.screen.options.count
        try await waitFor { pair.screen.captures > before + 4 }
        #expect(pair.screen.options.count == count)
        pair.client.openSession()
        pair.screen.editing = true
        try await waitFor { pair.client.session.editingText }
        pair.screen.inputAllowed = false
        pair.service.permissionChanged()
        try await waitFor { pair.client.session.target == nil }
        #expect(!pair.client.session.editingText && !pair.client.session.canControl)
    }
}

@MainActor @Test func approvedSessionNegotiatesFramesAndReleasesInput() async throws {
    let pair = try LocalPair()
    pair.screen.choices = .legacy
    defer { pair.finish() }
    try await pair.start()
    let client = pair.client
    #expect(pair.screen.approvals == 0 && pair.screen.captures == 0)
    #expect(client.library.recent.isEmpty && client.pins.isEmpty)
    try await pair.grant(control: true)
    #expect(client.session.media.frame?.width == 1920)
    #expect(client.endpoint == "127.0.0.1" && client.firstFrameMS != nil)
    #expect(client.session.picture.applied == Picture(resolution: .fullHD, rate: .thirty))
    #expect(client.library.recent.map(\.id) == [pair.record.id])
    #expect(client.pins[pair.record.id] != nil)
    pair.service.stopListening()
    #expect(!pair.host.host.accepting && pair.host.host.guests.count == 1)
    client.applyPicture(Picture(resolution: .hd, rate: .fifteen))
    try await waitFor { client.session.media.frame?.width == 1280 }
    #expect(client.session.picture.applied == Picture(resolution: .hd, rate: .fifteen))
    client.applyPicture(Picture(resolution: .qhd, rate: .thirty))
    #expect(client.session.picture.status == .unsupported && client.session.picture.applied?.rate == .fifteen)
    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 227))
    client.viewer?.send(.init(kind: .text, text: "中文"))
    client.viewer?.send(.init(kind: .down, x: 0.2, y: 0.8, code: 0))
    try await waitFor { pair.screen.events.count == 3 }
    client.session.showPreview(true)
    try await waitFor { pair.screen.events.count == 5 }
    #expect(pair.screen.held.keys.isEmpty && pair.screen.held.buttons.isEmpty)
    #expect(client.session.live && client.session.preview != nil)
    client.session.showPreview(false)
    #expect(client.session.preview == nil)
    try await waitFor { client.session.picture.measuredFPS != nil }
    let measured = try #require(client.session.picture.measuredFPS)
    #expect(measured > 0 && measured <= 17)
    print("Loopback test image, 1280x720, cap 15 fps, measured", measured)
    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 4))
    try await waitFor { pair.screen.held.keys.contains(4) }
    let guest = try #require(pair.host.host.guests.first)
    pair.host.stopGuest(guest.id)
    try await waitFor { client.session.target == nil }
    #expect(pair.screen.held.keys.isEmpty && pair.host.host.guests.isEmpty)
    #expect(client.session.media.frame == nil && !client.session.live)
    await client.forgetPairing(pair.record.id)
    let saved = try await client.pairingStore.pins()
    #expect(saved.isEmpty)
}

@MainActor @Test func consentDenialAndChangedIdentityNeverPublish() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    let request = try #require(pair.host.incoming)
    let client = pair.client
    let compare = try #require(client.pairing)
    client.viewer?.confirm(compare.id)
    pair.service.reply(request.id, allowControl: nil)
    try await waitFor { client.session.target == nil }
    #expect(client.session.problem == .refused && pair.screen.captures == 0)
    #expect(client.library.recent.isEmpty && client.pins.isEmpty)
    let other = try DeviceIdentity().credentials().fingerprint
    try await client.pairingStore.remember(other, for: pair.record.id)
    try await pair.start()
    #expect(client.session.problem == .changedPeer)
    #expect(client.session.media.frame == nil && pair.host.host.guests.isEmpty && client.pairing == nil)
}

@MainActor @Test func viewOnlyAndRevocationStopBothSides() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.screen.inputAllowed = false
    try await pair.start()
    try await pair.grant(control: false)
    let client = pair.client
    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 4))
    client.session.showPreview(true)
    #expect(!client.session.focused && client.session.live)
    pair.screen.screenAllowed = false
    pair.service.permissionChanged()
    try await waitFor { client.session.target == nil }
    #expect(pair.screen.events.isEmpty && !pair.host.host.accepting && pair.host.host.guests.isEmpty)
    #expect(client.session.preview == nil && client.session.media.frame == nil)
}

@MainActor @Test func stalledCaptureExpiresAndRecoveryNeedsFreshConsent() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: true)
    let client = pair.client
    let old = try #require(client.session.key)
    let date = client.library.recent.first?.lastUsed
    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 225))
    try await waitFor { pair.screen.held.keys.contains(225) }
    client.session.showPreview(true)
    pair.screen.stall = true
    try await waitFor { client.session.key != old }
    #expect(client.session.preview == nil && !client.session.live && client.session.media.frame == nil)
    try await waitFor { (client.pairing != nil && pair.host.incoming != nil) || client.session.problem != nil }
    let confirmation = try #require(client.pairing, "Failed to recover \(String(describing: client.session.problem))")
    let second = try #require(pair.host.incoming)
    #expect(pair.screen.held.keys.isEmpty && pair.host.host.guests.isEmpty)
    #expect(!client.session.canControl && client.session.phase == .reconnecting)
    #expect(client.session.key?.attempt == old.attempt && client.session.key?.scope != old.scope)
    pair.screen.stall = false
    pair.service.reply(second.id, allowControl: false)
    client.viewer?.confirm(confirmation.id)
    try await waitFor { client.session.phase == .connected }
    #expect(client.library.recent.first?.lastUsed == date && !client.session.canControl)
    #expect(pair.screen.events.filter { $0.kind == .keyDown }.count == 1)
}

@MainActor @Test func pendingRequestsAndStaleAnswersCannotShare() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    let guest = try #require(pair.host.incoming)
    let controller = try #require(pair.client.pairing)
    #expect(!pair.client.canToggleDemo)
    pair.client.navigate(.settings)
    #expect(pair.client.panel == .pairing && pair.client.pairing?.id == controller.id)
    pair.host.panel = .incoming
    pair.host.navigate(.all)
    #expect(pair.host.panel == .incoming && pair.host.incoming?.id == guest.id)
    pair.service.stopListening()
    pair.service.reply(guest.id, allowControl: true)
    pair.client.viewer?.confirm(controller.id)
    try await waitFor { pair.client.session.target == nil }
    #expect(pair.screen.approvals == 0 && pair.screen.captures == 0)
    #expect(pair.host.incoming == nil && pair.client.pairing == nil)
    #expect(pair.client.canToggleDemo && pair.host.panel == nil && pair.client.panel == nil)
    #expect(pair.client.library.recent.isEmpty && pair.client.pins.isEmpty)
}

@MainActor @Test func twoDirectionsCanRunAndStopIndependently() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: true)
    pair.client.library.roles.host = true
    let otherScreen = TestDesktop()
    let other = HostService(model: pair.client, desktop: otherScreen, loopbackOnly: true)
    pair.client.service = other
    other.start()
    try await waitFor { other.port != nil }
    let port = try #require(other.port)
    let record = Computer(name: "Return path", addresses: ["127.0.0.1"], kind: .desktop)
    pair.host.saveComputer(record)
    let key = try #require(pair.host.session.begin(record.id, preferences: .init()))
    pair.host.startViewer(record, token: key, port: port)
    try await waitFor { pair.host.pairing != nil && pair.client.incoming != nil }
    let outbound = try #require(pair.host.pairing)
    let inbound = try #require(pair.client.incoming)
    other.reply(inbound.id, allowControl: false)
    pair.host.viewer?.confirm(outbound.id)
    try await waitFor { pair.host.canvas }
    #expect(pair.client.canvas && pair.client.host.guests.count == 1 && pair.host.host.guests.count == 1)
    pair.client.disconnect()
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(pair.host.canvas && pair.client.host.guests.count == 1)
    other.shutdown()
    try await waitFor { pair.host.session.target == nil }
    #expect(pair.client.host.guests.isEmpty && pair.host.host.accepting)
}

@MainActor @Test func addressFallbackKeepsRecordAndRequiresTheSameIdentity() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.record.addresses = ["::1", "127.0.0.1"]
    pair.client.saveComputer(pair.record)
    try await pair.start()
    try await pair.grant(control: false)
    #expect(pair.client.endpoint == "127.0.0.1" && pair.client.library.computers.count == 1)
    let pinned = try #require(pair.client.pins[pair.record.id])
    pair.client.disconnect()
    try await waitFor { pair.host.host.guests.isEmpty }
    pair.record.addresses = ["127.0.0.1"]
    pair.client.saveComputer(pair.record)
    try await pair.start()
    #expect(pair.client.pairing?.host == pinned && !pair.client.session.established)
    #expect(pair.client.library.recent.map(\.id) == [pair.record.id])
    #expect(pair.host.host.guests.isEmpty)
}

@MainActor @Test func attendedTrustReconnectsOnlyAfterBothSidesConfirm() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let host = pair.host, client = pair.client
    let store = try #require(host.trustStore as? TestTrust)
    try await pair.start()
    let first = try #require(host.incoming)
    pair.screen.cursorPosition = .init(x: 0.3, y: 0.7)
    host.panel = .incoming
    pair.service.reply(first.id, allowControl: true, trust: true)
    #expect(store.devices.isEmpty && pair.screen.captures == 0)
    client.disconnect()
    try await waitFor { host.host.guests.isEmpty }
    #expect(store.devices.isEmpty)

    try await pair.start()
    let request = try #require(host.incoming)
    let compare = try #require(client.pairing)
    host.panel = .incoming
    pair.service.reply(request.id, allowControl: true, trust: true)
    client.viewer?.confirm(compare.id)
    try await waitFor { client.canvas }
    let saved = try #require(store.devices.first)
    #expect(saved.matches(TrustedDevice(host: request.host, controller: request.controller)))
    #expect(client.session.remoteCursor == pair.screen.cursorPosition)
    #expect(saved.displayName == PairDigits.localDeviceName)
    let legacy = TrustedDevice(host: saved.host, controller: saved.controller)
    store.devices = [try JSONDecoder().decode(TrustedDevice.self, from: JSONEncoder().encode(legacy))]
    #expect(store.devices.first?.displayName == L("Unnamed device"))
    #expect(client.pins[pair.record.id] == saved.host)
    client.disconnect()
    try await waitFor { host.host.guests.isEmpty }

    let token = try #require(client.session.begin(pair.record.id, preferences: Picture()))
    client.startViewer(pair.record, token: token, port: try #require(pair.service.port))
    try await waitFor { client.canvas || host.incoming != nil || client.session.problem != nil }
    #expect(client.session.canControl && client.canvas && client.pairing == nil && host.incoming == nil)
    #expect(store.devices == [saved])
    host.revokeTrust(legacy)
    try await waitFor { client.session.target == nil && host.host.guests.isEmpty }
    try await pair.start()
    #expect(host.incoming != nil && client.pairing != nil && !client.canvas)
}

@MainActor @Test func attendedTrustRejectsStaleOrUnsavedGrants() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let host = pair.host, client = pair.client
    let store = try #require(host.trustStore as? TestTrust)
    for condition in ["hidden", "revoked", "write failure"] {
        try await pair.start()
        let request = try #require(host.incoming)
        let compare = try #require(client.pairing)
        host.panel = .incoming
        host.windowPresented = condition != "hidden"
        store.failWrites = condition == "write failure"
        pair.service.reply(request.id, allowControl: true, trust: true)
        if condition == "revoked" { host.revokeTrust(nil) }
        client.viewer?.confirm(compare.id)
        try await waitFor { client.session.target == nil && host.host.guests.isEmpty }
        #expect(!client.canvas && store.devices.isEmpty && client.pins.isEmpty)
    }
    #expect(host.hostIssue == .secureStore)
}

@MainActor @Test func comparisonCardsReflectTheSameEphemeralIdentities() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    let inbound = try #require(pair.host.incoming)
    let outbound = try #require(pair.client.pairing)
    #expect(inbound.host.display == outbound.host.display)
    #expect(inbound.controller.display == outbound.controller.display)
    #expect(!inbound.requestingTrust)
    #expect(inbound.deviceName == PairDigits.localDeviceName)
    #expect(outbound.deviceName == pair.record.displayName)
    let number = try #require(inbound.requestNumber)
    #expect(number == outbound.requestNumber)
    #expect(number.wholeMatch(of: /[0-9]{4} [0-9]{4}/) != nil)
    #expect(inbound.approvalName == PairDigits.localDeviceName)
    #expect(outbound.approvalName == pair.record.displayName)
    var legacy = inbound
    legacy.requestNumber = nil
    #expect(legacy.approvalName == nil)
    legacy.requestingTrust = true
    #expect(legacy.approvalName == PairDigits.localDeviceName)
    legacy.deviceName = nil
    #expect(legacy.approvalName == nil)
    #expect(inbound.host.display != inbound.controller.display)
    #expect(pair.screen.captures == 0 && pair.host.host.guests.isEmpty && !pair.client.canvas)
    guard let target = ProcessInfo.processInfo.environment["FOMMI_UI_PROOF"] else { return }
    let preview = VStack(alignment: .leading, spacing: 17) {
        Label("Integration test · Loopback · Temporary certificates", systemImage: "testtube.2")
            .font(.headline).foregroundStyle(.secondary)
        HStack(alignment: .top, spacing: 18) {
            PairingCard(model: pair.client).padding(22).frame(width: 470)
                .background(.background, in: .rect(cornerRadius: 20))
            PairingCard(model: pair.host, incoming: true).padding(22).frame(width: 470)
                .background(.background, in: .rect(cornerRadius: 20))
        }
    }.padding(24).background(Color.mint.opacity(0.1)).background(.background)
    let renderer = ImageRenderer(content: preview)
    renderer.scale = 2
    let image = try #require(renderer.cgImage)
    let rep = NSBitmapImageRep(cgImage: image)
    let data = try #require(rep.representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: target), options: .atomic)
}

@MainActor @Test func incompleteNamedRequestNeverOpensApproval() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let client = try Link(address: "127.0.0.1", port: #require(pair.service.port), device: DeviceIdentity())
    defer { client.close() }
    _ = try await client.start()
    let check = try RequestCheck(client.connection, name: "Test")
    client.send(.init(type: .hello, requestName: "Test", requestCommitment: check.commitment(check.nonce)))
    let offer = try await client.read()
    #expect(offer.requestChallenge?.count == 32 && pair.host.incoming == nil)
    var different = check.nonce
    different[0] ^= 1
    client.send(.init(type: .requestReveal, requestNonce: different))
    await #expect(throws: Problem.self) { _ = try await client.read() }
    #expect(pair.host.incoming == nil && pair.screen.approvals == 0 && pair.screen.captures == 0)
}

@Test func clipboardPacketsRequireBoundedPlainText() throws {
    let bytes = Data(String(repeating: "?", count: 4096).utf8)
    let wire = try Packet(type: .clipboard, clipboardText: bytes).encode()
    #expect(try Packet.parse(Data(wire.dropFirst(4))).clipboardText == bytes)
    for invalid in [Data(), Data([0]), Data([255]), bytes + Data([1])] {
        #expect(throws: Problem.incompatible) { try Packet(type: .clipboard, clipboardText: invalid).encode() }
    }
    for invalid in [Packet(type: .clipboard), Packet(type: .hello, clipboardText: bytes),
                    Packet(type: .pull, acceptsClipboard: true), Packet(type: .clipboardResult)] {
        let data = try JSONEncoder().encode(invalid)
        #expect(throws: Problem.incompatible) { try Packet.parse(data) }
    }
}

@MainActor @Test func clipboardIsOffByDefault() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    #expect(!pair.host.clipboardEnabled && !pair.client.clipboardEnabled)
    try await pair.start()
    try await pair.grant(control: true)
    #expect(!pair.client.session.acceptsClipboard && pair.client.viewer?.sendClipboard("off") == false)
}

@MainActor @Test func clipboardResumesOnlyForRecentCopiesOnTheSameMac() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client, id = UUID()
    let store = ControllerStore(model: client)
    store.update(id, phase: .active)
    pair.host.clipboardEnabled = true
    client.clipboardEnabled = true
    try await pair.start()
    try await pair.grant(control: true)
    #expect(!client.newCopy(12, starting: true))
    #expect(client.newCopy(13, starting: false))
    #expect(!client.newCopy(13, starting: false))
    store.update(id, phase: .inactive)
    store.update(id, phase: .active)
    #expect(client.newCopy(14, starting: true))
    store.update(id, phase: .inactive)
    let expiry = try #require(client.clipboardMarker?.expires)
    store.update(id, phase: .active)
    #expect(!client.newCopy(15, starting: true, now: expiry))
    store.update(id, phase: .background)
    #expect(client.session.target == nil && client.clipboardMarker?.count == 15)
    try await waitFor { pair.host.host.guests.isEmpty }
    store.update(id, phase: .active)
    try await pair.start()
    pair.service.reply(try #require(pair.host.incoming?.id), allowControl: true)
    client.viewer?.confirm(try #require(client.pairing?.id))
    try await waitFor { client.canvas }
    #expect(client.newCopy(16, starting: true))
    store.update(id, phase: .inactive)
    client.pins[pair.record.id] = try DeviceIdentity().credentials().fingerprint
    #expect(client.clipboardMarker == nil)
    store.update(id, phase: .active)
    #expect(!client.newCopy(17, starting: true))
    client.clipboardEnabled = false
    #expect(client.clipboardMarker == nil)
}

@MainActor @Test func clipboardWritesRequireLiveControlAndHostConsent() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let session = pair.client.session
    pair.host.clipboardEnabled = true
    try await pair.start()
    let viewer = try #require(pair.client.viewer)
    pair.client.clipboardEnabled = true
    #expect(pair.client.automaticClipboardSession == nil)
    #expect(!viewer.sendClipboard("pending"))
    try await pair.grant(control: true)
    #expect(pair.client.automaticClipboardSession == session.key)
    pair.screen.clipboardBusy = true
    #expect(viewer.sendClipboard("temporary failure"))
    try await waitFor { session.clipboardState == .retry }
    #expect(pair.client.automaticClipboardSession == session.key)
    pair.screen.clipboardBusy = false
    try await Task.sleep(until: try #require(session.nextClipboardWrite), clock: .continuous)
    pair.client.panel = .picture(nil)
    #expect(pair.client.automaticClipboardSession == nil)
    pair.client.panel = nil
    pair.client.clipboardEnabled = false
    #expect(pair.client.automaticClipboardSession == nil)
    #expect(!viewer.sendClipboard(String(repeating: "字", count: 1366)))
    #expect(session.clipboardState == .invalid)
    let text = "测试\nFommi 🚀"
    #expect(viewer.sendClipboard(text))
    #expect(!viewer.sendClipboard("busy"))
    try await waitFor { session.clipboardState == .sent }
    #expect(pair.screen.clipboard == [text] && pair.screen.events.isEmpty)
    pair.host.clipboardEnabled = false
    #expect(viewer.sendClipboard("disabled"))
    try await waitFor { session.clipboardState == .disabled }
    #expect(!viewer.sendClipboard("still disabled"))
    pair.client.clipboardEnabled = true
    #expect(pair.client.automaticClipboardSession == nil)
    #expect(pair.screen.clipboard == [text] && session.canControl)
    pair.client.disconnect()
    #expect(session.clipboardState == .idle && !session.acceptsClipboard && !viewer.sendClipboard("stale"))
}

@MainActor @Test(arguments: [Session.ClipboardState.sending, .disabled, .retry])
func clipboardResetsOnReconnect(state: Session.ClipboardState) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.clipboardEnabled = true
    try await pair.start()
    try await pair.grant(control: true)
    let session = pair.client.session
    session.clipboardState = state
    session.nextClipboardWrite = .now
    session.invalidate(try #require(session.key), reason: .reconnecting)
    #expect(session.clipboardState == .idle && !session.acceptsClipboard && session.nextClipboardWrite == nil)
}

@MainActor @Test(arguments: [false, true])
func hostRejectsOutOfScopeInputIndependentlyOfControllerUI(clipboard: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.clipboardEnabled = clipboard
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let port = try #require(pair.service.port)
    let client = try Link(address: "127.0.0.1", port: port, device: DeviceIdentity())
    defer { client.close() }
    _ = try await client.start()
    client.send(.init(type: .hello))
    let offer = try await client.read()
    #expect(offer.type == .offer)
    #expect(offer.requestChallenge == nil)
    let request = try #require(pair.host.incoming)
    #expect(request.approvalName == nil)
    pair.service.reply(request.id, allowControl: false)
    let grant = try await client.read()
    #expect(grant.control == false)
    client.send(.init(type: .pull, picture: Picture()))
    let frame = try await client.read()
    _ = try await client.readImage(frame)
    let applied = try #require(frame.picture)
    #expect(offer.video == nil && frame.parameters == nil)
    #expect(offer.choices?.contains(applied) == true)
    if clipboard {
        client.send(.init(type: .clipboard, clipboardText: Data("view only".utf8)))
    } else {
        client.send(.init(type: .input, input: RemoteInput(kind: .keyDown, code: 4)))
    }
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(pair.screen.events.isEmpty && pair.screen.held.keys.isEmpty && pair.screen.clipboard.isEmpty)
}

@MainActor @Test func mobileWindowTracksAutoAndDrainsBeforeManualChanges() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: false)
    let session = pair.client.session
    #expect(session.receivedVideo == .jpeg)
    #expect(session.picture.applied == Picture(resolution: .fullHD, rate: .sixty))
    session.viewportPixels = CGSize(width: 1179, height: 663)
    try await waitFor { session.picture.applied?.resolution == .hd }
    #expect(session.picture.requested == Picture() && session.media.frame?.width == 1280)
    let manual = Picture(resolution: .r800x600, rate: .twenty)
    pair.client.applyPicture(manual)
    session.viewportPixels = CGSize(width: 2532, height: 1170)
    try await waitFor { session.picture.applied == manual }
    #expect(session.media.frame?.width == 800 && session.picture.requested == manual)
    let sd = Picture(resolution: .r854x480, rate: .sixty)
    pair.client.applyPicture(sd)
    try await waitFor { session.picture.applied == sd }
    #expect(session.media.frame?.height == 480 && session.media.frame?.width == 854)
    let stored = try #require(pair.client.library.computer(pair.record.id))
    #expect(stored.picture == pair.record.picture)
    pair.client.disconnect()
    #expect(session.viewportPixels == nil && session.media.frame == nil && session.receivedVideo == nil)
}

@MainActor @Test(.enabled(if: VideoEncoder.preferred(for: .h264) == .h264 && VideoDecoder.preferred.supports(.h264),
                          "Requires hardware H.264"))
func approvedVideoSessionUsesH264AndFallsBackToJPEGWithoutNewTrust() async throws {
    try await verifyVideoSession(.h264)
}

@MainActor @Test(.enabled(if: VideoEncoder.preferred(for: .hevc) == .hevc && VideoDecoder.preferred == .hevc,
                          "Requires hardware HEVC"))
func approvedVideoSessionPrefersHEVCAndPreservesConsent() async throws {
    try await verifyVideoSession(.hevc)
}

@MainActor private func verifyVideoSession(_ codec: Packet.Video) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let encoder = VideoEncoder(rate: .sixty)
    await encoder.prepare(width: 1280, height: 720, preferred: codec)
    let frame = ScreenFrame(pixels: try testScreenPixels(width: 1280, height: 720), received: .now)
    pair.screen.frameSource = { _, requested in
        try #require(requested?.supports(codec) == true)
        return try await frame.encode(using: encoder)
    }
    try await pair.start()
    try await pair.grant(control: true)
    let session = pair.client.session
    try await waitFor { pair.screen.captures > 4 }
    #expect(session.receivedVideo == codec && session.media.frame?.width == 1280)
    pair.screen.frameSource = nil
    let next = Picture(resolution: .r800x450, rate: .sixty)
    pair.client.applyPicture(next)
    try await waitFor { session.picture.applied == next }
    #expect(session.receivedVideo == .jpeg && session.media.frame?.width == 800)
    #expect(pair.screen.approvals == 1 && pair.client.pins.count == 1 && session.canControl)
    pair.screen.screenAllowed = false
    pair.service.permissionChanged()
    try await waitFor { session.target == nil }
    #expect(session.receivedVideo == nil && !session.canControl)
}

@MainActor @Test func hostBoundsOrderedPullsAndCancelsExtraWork() async throws {
    for video: Packet.Video? in [nil, .jpeg] {
        let pair = try LocalPair()
        defer { pair.finish() }
        pair.service.start()
        try await waitFor { pair.service.port != nil }
        let client = try Link(address: "127.0.0.1", port: #require(pair.service.port), device: DeviceIdentity())
        defer { client.close() }
        _ = try await client.start()
        client.send(.init(type: .hello, video: video))
        let offer = try await client.read()
        #expect(offer.type == .offer && offer.video == video)
        pair.service.reply(try #require(pair.host.incoming?.id), allowControl: false)
        let grant = try await client.read()
        #expect(grant.control == false && pair.screen.captures == 0)
        let pull = Packet(type: .pull, picture: Picture(resolution: .hd, rate: .sixty))
        client.send(pull)
        let first = try await client.read()
        _ = try await client.readImage(first)
        #expect(first.parameters == nil)
        pair.screen.stall = true
        client.send(pull)
        try await waitFor { pair.screen.captures == 2 }
        if video != nil { client.send(pull) }
        client.send(pull)
        try await waitFor({ pair.host.host.guests.isEmpty }, seconds: 2)
        #expect(pair.screen.captures == 2 && pair.screen.events.isEmpty)
        #expect(pair.host.host.accepting && pair.host.hostIssue == nil)
    }
}

@MainActor @Test func quicLaneAuthenticatesAndDeliversVideo() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let device = try DeviceIdentity()
    let link = try Link(address: "127.0.0.1", port: #require(pair.service.port), device: device)
    defer { link.close() }
    let expected = try await link.start()
    link.send(.init(type: .hello, video: .hevc))
    _ = try await link.read()
    pair.service.reply(try #require(pair.host.incoming?.id), allowControl: false)
    _ = try await link.read()
    let client = VideoLane()
    defer { client.close() }
    link.send(Packet(type: .pull, picture: Picture(), video: .hevc, budget: 100, datagrams: true))
    var header = try await link.read()
    if header.type == .frame {
        _ = try await link.readImage(header)
        header = try await link.read()
    }
    let server = try #require(pair.service.lane)
    try client.dial(on: link, device: device, peer: expected, nonce: #require(header.laneID))
    try await waitFor({ server.ready && client.ready }, seconds: 3)
    let sample = CursorSample(serial: 5, point: .init(x: 0.2, y: 0.4))
    #expect(!server.sendCursor(sample))
    server.enhanced = true
    client.enhanced = true
    var receivedCursor: CursorSample?
    client.onCursor = { receivedCursor = $0 }
    #expect(server.sendCursor(sample))
    try await waitFor { receivedCursor?.serial == sample.serial }
    #expect(receivedCursor?.point == sample.point)
    let data = Data(repeating: 39, count: 4100)
    let burst = try #require(server.transmit(data))
    let received = await client.read(burst)
    #expect(received == data)
    let tooLarge = Data(count: 32 * BurstHeader.chunk + 1)
    #expect(server.transmit(tooLarge, limit: 32) == nil)
    let paced = Data(repeating: 7, count: 8 * BurstHeader.chunk)
    let header2 = try #require(server.transmit(paced, limit: 16))
    #expect(header2.id == burst.id + 1 && server.transmit(data, limit: 16) == nil)
    let next = await client.read(header2)
    #expect(next == paced)
    let timedOut = await client.read(BurstHeader(id: header2.id + 1, bytes: 100), relayFPS: 60)
    #expect(timedOut == nil && !client.stopped)
}

@MainActor @Test(.enabled(if: VideoEncoder.preferred(for: .hevc) == .hevc && VideoDecoder.preferred == .hevc))
func quicLossResumesOnTLSWithFreshKeyAndSameConsent() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let encoder = VideoEncoder(rate: .sixty)
    let frame = ScreenFrame(pixels: try testScreenPixels(width: 1280, height: 720), received: .now)
    var generation = -1
    pair.screen.frameSource = { [weak screen = pair.screen] _, _ in
        if let screen, generation != screen.resets {
            generation = screen.resets
            await encoder.prepare(width: 1280, height: 720, preferred: .hevc)
        }
        return try await frame.encode(using: encoder)
    }
    try await pair.start()
    try await pair.grant(control: true)
    let session = pair.client.session
    try await waitFor({ session.measurements?.usedDatagrams == true }, seconds: 4)
    let key = session.key
    // Omit the reliable descriptor for one sequence number. A graceful socket
    // close may immediately resume TCP without losing a single coded frame.
    let lane = try #require(pair.service.lane)
    _ = try #require(lane.transmit(Data([0x01])))
    try await waitFor({ pair.screen.resets == 1 && session.measurements?.usedDatagrams == false }, seconds: 5)
    #expect(session.key == key && session.canControl && pair.screen.approvals == 1)
    #expect(session.receivedVideo == .hevc && session.media.display?.pixels != nil)
}

@MainActor @Test(.enabled(if: VideoEncoder.preferred(for: .hevc) == .hevc && VideoDecoder.preferred == .hevc))
func tileStreamAutoResizeKeepsItsBaseAcrossPendingManualChange() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let encoder = VideoEncoder(rate: .sixty)
    await encoder.prepare(width: 1280, height: 720, preferred: .hevc)
    let frame = ScreenFrame(pixels: try testScreenPixels(width: 1280, height: 720), received: .now)
    let refiner = ScreenRefinement()
    _ = await refiner.update(frame, enabled: false, idle: false)
    let patch = await refiner.update(frame, enabled: true, idle: true)
    let detail = try #require(patch)
    let manual = Picture(resolution: .r800x600, rate: .twenty)
    try await pair.start()
    try await pair.grant(control: false)
    let session = pair.client.session
    let original = session.key
    #expect(session.picture.applied?.resolution == .fullHD)
    var autoFrames = 0
    pair.screen.frameSource = { [weak client = pair.client, weak screen = pair.screen] settings, _ in
        if settings.resolution != .hd {
            let fallback = try #require(screen)
            return try await fallback.jpeg(settings)
        }
        autoFrames += 1
        if autoFrames == 1 {
            // Change the requested target before the first HD response reaches the viewer.
            client?.applyPicture(manual)
            return try await frame.encode(using: encoder)
        }
        return detail
    }
    session.viewportPixels = CGSize(width: 1179, height: 663)
    try await waitFor { session.picture.applied == manual || session.problem != nil }
    #expect(autoFrames >= 2 && session.problem == nil)
    #expect(session.key == original && session.picture.applied == manual)
    #expect(session.media.display?.width == 800 && pair.screen.approvals == 1)
}

@MainActor @Test func rapidMotionKeepsFinalPositionAndButtonOrder() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: true)
    let client = pair.client
    let viewer = try #require(client.viewer)
    client.session.focus()
    func burst() -> Bool {
        for i in 0...512 {
            if !viewer.send(.init(kind: .move, x: Double(i) / 512, y: 0.5)) { return false }
        }
        return true
    }
    try #require(burst())
    try await waitFor { pair.screen.events.last?.x == 1 }
    let down = RemoteInput(kind: .down, x: 0.2, y: 0.3, code: 0)
    let up = RemoteInput(kind: .up, x: 1, y: 0.5, code: 0)
    try #require(viewer.send(down))
    try #require(burst())
    try #require(viewer.send(up))
    try await waitFor { pair.screen.events.last == up }
    let events = pair.screen.events
    #expect(events.filter { $0.kind != .move } == [down, up])
    #expect(events.dropLast().last == RemoteInput(kind: .move, x: 1, y: 0.5))
    #expect(pair.screen.held.buttons.isEmpty && client.session.canControl)
    client.session.blur()
    #expect(!viewer.send(down))
}
