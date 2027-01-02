import AVFAudio
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Fommi

actor TemporaryVault: PairingStore {
    let device: DeviceIdentity
    var saved = [UUID: Fingerprint]()
    init() throws { device = try DeviceIdentity() }
    func storedIdentity() -> DeviceIdentity? { device }
    func identity() -> DeviceIdentity { device }
    func pins() -> [UUID: Fingerprint] { saved }
    func remember(_ peer: Fingerprint, for device: UUID) { saved[device] = peer }
    func forget(_ device: UUID) { saved[device] = nil }
}

@MainActor
final class TestDesktop: HostDesktop {
    var supportsTrust = true
    var cursorPosition: CursorPosition?
    var screenAllowed = true
    var inputAllowed = true
    var choices = PictureCapabilities.jpeg
    var frameSource: ((Fommi.Picture, Packet.Video?) async throws -> EncodedFrame)?
    var resets = 0
    func restartVideo() { resets += 1 }
    var captures = 0
    var audio: AsyncStream<Data>.Continuation?
    func startAudio() throws -> AsyncStream<Data> {
        let packets = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(3))
        audio = packets.continuation
        return packets.stream
    }
    func stopAudio() { audio?.finish(); audio = nil }
    var stall = false
    var approvals = 0
    var options: [DesktopOptions] = []
    var editing = false
    var events = [RemoteInput]()
    var clipboard: [String] = []
    var clipboardReads = 0
    var clipboardBytes: Data?
    func readClipboard() -> Data? {
        clipboardReads += 1
        return clipboardBytes
    }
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
    let suite = "dev.terrytan.Fommi.integration." + UUID().uuidString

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

@MainActor @Test func sharingPowerFollowsTheListener() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let power = pair.host.sharingPower
    var acquired = 0, released = 0
    func enable() {
        pair.service.setKeepAwake(true) {
            acquired += 1
            return { released += 1 }
        }
    }
    enable()
    #expect(acquired == 0 && !power.active)
    pair.screen.inputAllowed = false
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    #expect(!power.active && !power.unavailable)
    pair.service.setKeepAwake(true) { nil }
    #expect(!power.active && power.unavailable && pair.host.host.accepting)
    enable()
    enable()
    #expect(acquired == 1 && power.active && !power.unavailable)
    pair.host.windowPresented = false
    #expect(power.active)
    pair.service.setKeepAwake(false)
    #expect(!power.active && released == 1 && pair.host.host.accepting)
    enable()
    pair.host.allowConnections(false)
    #expect(!power.active && released == 2 && !pair.host.host.accepting)
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    #expect(!power.active)
    pair.screen.screenAllowed = false
    enable()
    #expect(acquired == 2 && !power.active && pair.service.port == nil)
}

@MainActor @Test func sharingInterruptionsRevokeControlAndNeverResume() async throws {
    let events: [(Notification.Name, SharingInterruption)] = [
        (NSWorkspace.screensDidSleepNotification, .displaySleep),
        (NSWorkspace.willSleepNotification, .systemSleep),
        (Notification.Name("com.apple.screenIsLocked"), .lock),
        (NSWorkspace.sessionDidResignActiveNotification, .userSwitch)
    ]
    for (event, expected) in events {
        let pair = try LocalPair()
        defer { pair.finish() }
        try await pair.start()
        try await pair.grant(control: true)
        var releases = 0
        pair.service.setKeepAwake(true) { { releases += 1 } }
        pair.client.session.focus()
        pair.client.viewer?.send(.init(kind: .keyDown, code: 4))
        try await waitFor { !pair.screen.held.keys.isEmpty }
        pair.host.suspendSessions(for: event)
        #expect(pair.screen.held.keys.isEmpty && pair.host.host.guests.isEmpty)
        #expect(pair.host.sharingInterruption == expected && releases == 1)
        pair.host.suspendSessions(for: NSWorkspace.screensDidSleepNotification)
        pair.host.suspendSessions(for: NSWorkspace.didWakeNotification)
        pair.host.suspendSessions(for: NSWorkspace.sessionDidBecomeActiveNotification)
        #expect(pair.host.sharingInterruption == expected && releases == 1)
        #expect(pair.service.port == nil && !pair.host.host.accepting && !pair.host.sharingPower.active)
        try await waitFor { pair.client.session.target == nil }
        #expect(!pair.client.session.canControl && pair.client.session.media.frame == nil)
    }
}

@MainActor @Test func sharingPowerRechecksWaitingHost() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try #require(pair.host.startingHost)
    pair.screen.screenAllowed = false
    pair.service.permissionChanged()
    #expect(!pair.host.startingHost && pair.host.hostIssue == .capture)
    pair.screen.screenAllowed = true
    pair.service.start()
    pair.host.suspendSessions(for: SharingInterruption.screenLocked)
    #expect(!pair.host.startingHost && pair.host.sharingInterruption == .lock)
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    #expect(pair.host.sharingInterruption == nil && !pair.host.sharingPower.active)
    pair.host.panel = .controlCode
    pair.service.openCode()
    try #require(pair.host.controlCode != nil)
    pair.service.setKeepAwake(true) { {} }
    pair.screen.screenAllowed = false
    try await waitFor { pair.service.port == nil }
    #expect(!pair.host.sharingPower.active && pair.host.controlCode == nil)
    #expect(!pair.host.host.accepting && pair.host.hostIssue == .capture && pair.screen.approvals == 0)
}

@MainActor @Test func sharingPowerCannotExtendInputAccess() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: true)
    pair.service.setKeepAwake(true) { {} }
    pair.client.session.focus()
    pair.client.viewer?.send(.init(kind: .keyDown, code: 4))
    try await waitFor { !pair.screen.held.keys.isEmpty }
    pair.screen.inputAllowed = false
    pair.service.permissionChanged()
    #expect(pair.screen.held.keys.isEmpty && pair.host.host.guests.isEmpty && pair.host.host.accepting)
    // A lost final packet can instead lead to a new, unapproved request.
    try await waitFor { pair.client.session.target == nil || pair.host.incoming != nil }
    #expect(!pair.client.session.canControl && pair.client.session.media.frame == nil)
    #expect(pair.screen.approvals == 1 && pair.host.host.guests.isEmpty)
    pair.host.library.roles.host = false
    pair.service.permissionChanged()
    #expect(!pair.host.sharingPower.active && pair.service.port == nil)
    try await waitFor { pair.client.session.target == nil }
}

@MainActor @Test func sharingPowerLeavesDemoAlone() {
    let demo = Workspace(demoAt: .now)
    demo.library.roles.host = true
    demo.allowConnections(true)
    let service = HostService(model: demo, desktop: TestDesktop(), loopbackOnly: true)
    service.setKeepAwake(true) { Issue.record("Demo requested idle sleep prevention"); return nil }
    demo.suspendSessions(for: SharingInterruption.screenLocked)
    #expect(demo.host.accepting && !demo.sharingPower.active && demo.sharingInterruption == nil)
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

@MainActor @Test func deviceStatusDistinguishesConnectionFailures() throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client, record = pair.record
    let unknown = client.status(record).text
    let other = Computer(name: "Other", addresses: record.addresses, kind: .mini)
    client.saveComputer(other)
    var labels = Set<String>()
    for reason in [Problem.nameResolution, .noRoute, .portClosed, .localNetwork, .changedPeer, .timeout] {
        client.connect(record.id)
        #expect(client.status(record).text == Phase.connecting.title)
        client.invalidatePaths()
        client.disconnect(reason)
        client.selection = other.id
        let state = client.status(record)
        #expect(!state.available && state.text != unknown)
        #expect(client.connectionNotice == reason && client.session.problemTarget == record.id)
        #expect(client.noticeText(reason).contains(record.displayName))
        #expect(client.status(other).text == unknown)
        #expect(client.status(record, at: .now + .seconds(31)).text == unknown)
        labels.insert(state.text)
    }
    #expect(labels.count == 6)
    client.invalidatePaths()
    #expect(client.connectionNotice == nil && client.status(record).text == unknown)
    client.connect(record.id)
    client.disconnect(.cancelled)
    #expect(client.connectionNotice == nil && client.status(record).text == unknown)
}

@MainActor @Test func deviceCheckUsesOneSavedAddressWithoutStartingASession() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let port = try #require(pair.service.port)
    let client = pair.client, id = pair.record.id
    var record = pair.record
    record.addresses.append("saved.local")
    client.saveComputer(record)
    let peer = try await pair.host.pairingStore.identity().credentials().fingerprint
    var opened = [String]()
    let open: (String, DeviceIdentity) throws -> Fommi.Link = { address, identity in
        opened.append(address)
        return try Fommi.Link(address: "127.0.0.1", port: port, device: identity)
    }
    client.checkDevice(id, address: "not-saved.local", open: open)
    #expect(client.paths.isEmpty)
    client.checkDevice(id, address: "saved.local", open: open)
    client.checkDevice(id, address: "127.0.0.1", open: open)
    #expect(client.paths[id] == .probing && !client.canCheck(record))
    try await waitFor { client.paths[id] != .probing }
    #expect(opened == ["saved.local"])
    #expect(client.recentPath(id)?.outcome == .replied(verified: false))
    #expect(client.recentPath(id)?.address == "saved.local" && !client.status(record).available)
    #expect(try await client.pairingStore.pins().isEmpty)

    try await client.pairingStore.remember(peer, for: id)
    await client.refreshPins()
    #expect(client.paths[id] == nil)
    client.checkDevice(id, address: "127.0.0.1", open: open)
    try await waitFor { client.paths[id] != .probing }
    #expect(client.status(record).available)
    guard case let .recent(_, _, expiry) = client.paths[id] else {
        Issue.record("Missing verified result")
        return
    }
    #expect(!client.status(record, at: expiry).available)
    #expect(client.recentPath(id, at: expiry) == nil)
    client.invalidatePaths()
    #expect(!client.status(record).available && client.paths.isEmpty)

    let wrong = try DeviceIdentity().credentials().fingerprint
    try await client.pairingStore.remember(wrong, for: id)
    await client.refreshPins()
    client.checkDevice(id, address: "saved.local", open: open)
    try await waitFor { client.paths[id] != .probing }
    #expect(client.recentPath(id)?.outcome == .failed(.changedPeer))
    #expect(!client.status(record).available && client.pins[id] == wrong)
    #expect(client.library.computer(id) == record && client.library.recent.isEmpty)
    #expect(client.session.key == nil && client.viewer == nil && client.connectionNotice == nil)
    #expect(pair.host.incoming == nil && pair.screen.approvals == 0 && pair.screen.captures == 0)
}

@MainActor @Test func deviceCheckDiscardsSupersededResultsAndRespectsRelayOnly() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client, id = pair.record.id
    client.recordPath(.failed(.noRoute), for: id, expires: .now)
    try await waitFor { client.paths[id] == nil }
    client.checkDevice(id, address: "127.0.0.1") { _, _ in
        client.invalidatePaths()
        throw Problem.portClosed
    }
    try await waitFor { client.paths[id] != .probing }
    #expect(client.paths.isEmpty)
    client.checkDevice(id, address: "127.0.0.1") { _, _ in
        Issue.record("Check should have been cancelled before opening a socket")
        throw Problem.noRoute
    }
    let other = Computer(name: "Other", addresses: ["127.0.0.2"], kind: .mini)
    client.saveComputer(other)
    let pending = try #require(client.probe?.task)
    client.connect(other.id)
    #expect(pending.isCancelled && client.paths[id] == nil)
    client.disconnect()
    await pending.value
    client.checkDevice(id, address: "127.0.0.1") { _, _ in throw Problem.noRoute }
    let same = try #require(client.probe?.task)
    client.connect(id)
    client.disconnect(.nameResolution)
    await same.value
    #expect(client.recentPath(id)?.outcome == .failed(.nameResolution))
    client.checkDevice(id, address: "127.0.0.1") { _, _ in throw Problem.cancelled }
    try await waitFor { client.paths[id] == nil }
    client.checkDevice(id, address: "127.0.0.1") { _, _ in throw Problem.timeout }
    try await waitFor { client.paths[id] != .probing }
    let outcome = try #require(client.recentPath(id)?.outcome)
    #expect(outcome == .failed(.timeout))
    #expect(client.connectionNotice == nil)
    #expect(outcome.guidance(forCheck: true) != Problem.timeout.message)
    var edited = pair.record
    edited.nickname = "New name"
    client.saveComputer(edited)
    #expect(client.recentPath(id)?.outcome == outcome)
    edited.addresses = ["new.local"]
    client.saveComputer(edited)
    #expect(client.paths.isEmpty)
    let pin = try await pair.host.pairingStore.identity().credentials().fingerprint
    client.library.update(id) {
        $0.bridge = BridgeRoute(computer: UUID(), bridgePin: pin, destination: pin, automatic: false)
    }
    client.checkDevice(id, address: "new.local") { _, _ in Issue.record("Bypassed relay"); throw Problem.noRoute }
    #expect(client.paths.isEmpty)
    let demo = Workspace(demoAt: .distantPast)
    let sample = try #require(demo.library.pinned.first)
    demo.invalidatePaths()
    #expect(!demo.canCheck(sample) && demo.status(sample).available)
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

@MainActor @Test func developerInputKeepsShortcutsAndPromptsSeparate() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.clipboardEnabled = true
    try await pair.start()
    try await pair.grant(control: true)
    pair.client.controls.voice = .developer
    #expect(pair.screen.events.isEmpty)
    let prompt = try #require(DeveloperPrompt("Look at\nthis"))
    let shortcut = TerminalShortcut.previous.events
    #expect(pair.client.sendControlKeys(shortcut))
    try await waitFor { pair.screen.events.count >= shortcut.count }
    #expect(pair.screen.events == shortcut)
    #expect(pair.client.sendControlKeys(prompt.events))
    let expected = shortcut + prompt.events
    try await waitFor { pair.screen.events.count >= expected.count }
    #expect(pair.screen.events == expected)
    #expect(pair.screen.held.keys.isEmpty && pair.screen.clipboard.isEmpty)
    pair.client.navigate(.all)
    #expect(!pair.client.sendControlKeys(prompt.events))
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
    #expect(client.session.recovery == nil)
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
    #expect(client.session.problem == .ended, "Unexpected termination: \(String(describing: client.session.problem))")
    #expect(client.session.recovery == nil)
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
    client.session.transform.zoom(by: 2, at: .init(x: 0.25, y: 0.75))
    let transform = client.session.transform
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
    #expect(client.session.transform == transform)
    #expect(pair.screen.events.filter { $0.kind == .keyDown }.count == 1)
    pair.screen.stall = true
    try await waitFor { client.session.target == nil || client.pairing != nil }
    #expect(client.viewer == nil && client.session.problem == .lost)
    #expect(client.session.recovery?.target == pair.record.id && client.session.recovery?.transform == transform)
    client.invalidatePaths()
    #expect(client.connectionNotice == .lost)
    client.session.finish(nil)
    #expect(client.session.recovery == nil)
}

@MainActor @Test func backgroundRecoveryStartsOneFreshAttemptAndRestoresOnlyTheView() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client, scene = UUID(), id = pair.record.id
    let store = ControllerStore(model: client)
    store.update(scene, phase: .active)
    try await pair.start()
    try await pair.grant(control: true)
    let session = client.session
    let old = try #require(session.key)
    let viewer = try #require(client.viewer)
    session.transform.zoom(by: 3, at: .init(x: 0.2, y: 0.7))
    let view = session.transform
    session.focus()
    session.press(4)
    #expect(viewer.send(.init(kind: .keyDown, code: 4)))
    try await waitFor { pair.screen.held.keys.contains(4) }
    client.panel = .keyboard
    store.update(scene, phase: .background)
    store.update(scene, phase: .active)
    store.update(scene, phase: .active)
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(client.viewer == nil && session.key == nil && session.recovery?.target == id)
    #expect(!client.canvas && session.media.frame == nil && !session.canControl && client.panel == nil)
    #expect(session.held.isEmpty && pair.screen.held.keys.isEmpty && pair.host.incoming == nil)
    let relaunched = Workspace(storage: try #require(UserDefaults(suiteName: pair.suite + ".client")))
    #expect(relaunched.library.computer(id) != nil && relaunched.session.recovery == nil)

    client.connect(id)
    let next = try #require(session.key)
    client.connect(id)
    #expect(next.attempt != old.attempt && session.key == next && session.recovery == nil)
    try await waitFor { client.pairing != nil && pair.host.incoming != nil }
    #expect(session.transform == PictureTransform() && !session.canControl && !client.canvas)
    pair.service.reply(try #require(pair.host.incoming?.id), allowControl: false)
    client.viewer?.confirm(try #require(client.pairing?.id))
    try await waitFor { client.canvas }
    #expect(session.transform == view && !session.canControl && !session.focused)
    #expect(!viewer.send(.init(kind: .keyDown, code: 4)))
    #expect(pair.screen.events.filter { $0.kind == .keyDown }.count == 1)
    client.disconnect()
    store.update(scene, phase: .background)
    #expect(session.recovery == nil)
}

@MainActor @Test(arguments: [false, true])
func backgroundRecoveryRejectsChangedIdentityBeforeDialing(replaceController: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client, scene = UUID(), id = pair.record.id
    let store = ControllerStore(model: client)
    store.update(scene, phase: .active)
    try await pair.start()
    try await pair.grant(control: false)
    store.update(scene, phase: .background)
    try await waitFor { pair.host.host.guests.isEmpty }
    if replaceController {
        let pin = try #require(client.pins[id])
        client.pairingStore = try TemporaryVault()
        try await client.pairingStore.remember(pin, for: id)
    } else {
        try await client.pairingStore.forget(id)
    }
    store.update(scene, phase: .active)
    client.connect(id)
    try await waitFor { client.session.target == nil || client.pairing != nil }
    #expect(client.session.problem == .changedPeer && client.session.recovery == nil)
    #expect(pair.host.incoming == nil && client.viewer == nil && client.session.media.frame == nil)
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

@MainActor @Test(arguments: [false, true])
func twoDirectionsCanRunAndStopIndependently(revoke: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    let request = try #require(pair.host.incoming)
    let device = TrustedDevice(host: request.host, controller: request.controller)
    let store = try #require(pair.host.trustStore as? TestTrust)
    store.devices = [device]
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
    let firstKey = pair.client.session.key
    if revoke {
        pair.client.session.focus()
        #expect(pair.client.viewer?.send(.init(kind: .keyDown, code: 4)) == true)
        pair.host.revokeTrust(device)
    } else { pair.client.disconnect() }
    try await waitFor { pair.host.host.guests.isEmpty && pair.client.session.key != firstKey }
    #expect(pair.client.session.target == nil && pair.client.session.problem == .ended)
    #expect(pair.screen.events.isEmpty)
    #expect(store.devices.isEmpty == revoke && pair.host.pins[record.id] == device.controller)
    #expect(pair.host.canvas && pair.client.host.guests.count == 1)
    other.shutdown()
    try await waitFor { pair.host.session.target == nil }
    #expect(pair.client.host.guests.isEmpty && pair.host.host.accepting)
}

@MainActor @Test(arguments: [false, true])
func addressFallbackSkipsSilentSocketButStopsAtWrongPeer(silent: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let host = try DeviceIdentity()
    let listener = try Listener(device: host, loopbackOnly: true)
    var sockets = [Fommi.Link]()
    defer { listener.stop(); sockets.forEach { $0.close() } }
    listener.start { issue in
        if let issue { Issue.record("Listener failed: \(issue)") }
    } accept: { connection in
        let channel = Fommi.Link(connection)
        sockets.append(channel)
        if silent && sockets.count == 1 { return }
        Task {
            do {
                _ = try await channel.start()
                if silent, try await channel.read().type == .hello { channel.send(Packet(type: .busy)) }
            } catch { if silent { Issue.record(error) } }
        }
    }
    try await waitFor { listener.port != nil }
    let pin = try (silent ? host : DeviceIdentity()).credentials().fingerprint
    try await pair.client.pairingStore.remember(pin, for: pair.record.id)
    pair.record.addresses = ["127.0.0.1", "localhost"]
    let key = try #require(pair.client.session.begin(pair.record.id, preferences: Picture()))
    pair.client.startViewer(pair.record, token: key, port: try #require(listener.port))
    try await waitFor { pair.client.session.problem != nil }
    #expect(sockets.count == (silent ? 2 : 1))
    #expect(pair.client.session.problem == (silent ? .busy : .changedPeer))
    #expect(pair.client.pairing == nil && pair.client.library.recent.isEmpty)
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
    client.viewer?.setAudio(true)
    try await waitFor { host.host.guests.first?.audio != nil }
    let audio = try #require(host.host.guests.first?.audio)
    pair.service.answerAudio(audio.id, allow: true)
    #expect(pair.screen.audio != nil)
    client.disconnect()
    try await waitFor { host.host.guests.isEmpty }
    #expect(pair.screen.audio == nil)

    let token = try #require(client.session.begin(pair.record.id, preferences: Picture()))
    client.startViewer(pair.record, token: token, port: try #require(pair.service.port))
    try await waitFor { client.canvas || host.incoming != nil || client.session.problem != nil }
    #expect(client.session.canControl && client.canvas && client.pairing == nil && host.incoming == nil)
    pair.service.answerAudio(audio.id, allow: true)
    #expect(client.session.audio == .off && host.host.guests.first?.audio == nil && pair.screen.audio == nil)
    #expect(store.devices == [saved])
    host.revokeTrust(legacy)
    try await waitFor { client.session.target == nil && host.host.guests.isEmpty }
    try await pair.start()
    #expect(host.incoming != nil && client.pairing != nil && !client.canvas)
}

@MainActor @Test func revocationIsScopedToBothIdentitiesAndDisconnectKeepsTrust() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let host = pair.host, client = pair.client
    let store = try #require(host.trustStore as? TestTrust)
    try await pair.start()
    let request = try #require(host.incoming)
    let device = TrustedDevice(host: request.host, controller: request.controller, name: request.deviceName)
    let other = try DeviceIdentity().credentials().fingerprint
    let oldHost = TrustedDevice(host: other, controller: request.controller, name: device.name)
    let namesake = TrustedDevice(host: request.host, controller: other, name: device.name)
    store.devices = [oldHost, namesake]
    try await pair.grant(control: false)
    let guest = try #require(host.host.guests.first)
    #expect(host.guest(for: oldHost) == nil && host.guest(for: namesake) == nil)
    host.revokeTrust(oldHost)
    #expect(store.devices == [namesake])
    try #require(host.host.guests.first?.id == guest.id)

    store.devices = [device, namesake]
    host.revokeTrust(namesake)
    #expect(host.guest(for: device)?.canControl == false)
    host.stopGuest(guest.id)
    #expect(host.host.guests.isEmpty && host.host.accepting && store.devices == [device])
    try await waitFor { client.session.target == nil }

    let token = try #require(client.session.begin(pair.record.id, preferences: Picture()))
    client.startViewer(pair.record, token: token, port: try #require(pair.service.port))
    try await waitFor { client.canvas || host.incoming != nil || client.session.problem != nil }
    host.stopGuest(guest.id)
    #expect(client.session.canControl && host.guest(for: device)?.canControl == true)
    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 4))
    try await waitFor { pair.screen.held.keys.contains(4) }
    host.revokeTrust(device)
    #expect(host.host.guests.isEmpty && pair.screen.held.keys.isEmpty && store.devices.isEmpty)
    try await waitFor { client.session.target == nil }
    #expect(client.session.media.frame == nil && client.pins[pair.record.id] == device.host)
}

@MainActor @Test(arguments: [false, true])
func failedRevocationStopsAdmissionsButKeepsUnrelatedViewing(readFailure: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    let host = pair.host
    let store = try #require(host.trustStore as? TestTrust)
    let request = try #require(host.incoming)
    let other = TrustedDevice(host: request.host, controller: try DeviceIdentity().credentials().fingerprint)
    store.devices = [other]
    try await pair.grant(control: false)
    let guest = try #require(host.host.guests.first)
    store.failReads = readFailure
    store.failWrites = !readFailure
    #expect(!host.revokeTrust(other))
    #expect(host.hostIssue == .secureStore && !host.host.accepting)
    #expect(host.trustReadFailed == readFailure && store.devices == [other])
    if !readFailure { #expect(host.trustedDevices == [other]) }
    #expect(host.host.guests.first?.id == guest.id)
    store.failReads = false
    store.failWrites = false
    #expect(host.revokeTrust(nil))
    #expect(host.hostIssue == nil && store.devices.isEmpty && host.host.guests.first?.id == guest.id)
}

private let primary = HostDisplay(id: 1, name: "Main", isMain: true,
                                  bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                  pixels: CGSize(width: 2880, height: 1800), rotation: 0, modeID: 1, serial: 10)
private let secondary = HostDisplay(id: 2, name: "Left", isMain: false,
                                    bounds: CGRect(x: -900, y: -300, width: 900, height: 1440),
                                    pixels: CGSize(width: 2880, height: 1800), rotation: 90, modeID: 2, serial: 20)

@MainActor @Test func hostDisplayCoordinatesMatchOnlyTheApprovedCapture() {
    let display = secondary
    #expect(!MacDesktop(display: display).supportsTrust && MacDesktop(display: primary).supportsTrust)
    #expect(primary.captureSize == primary.pixels)
    #expect(display.captureSize == CGSize(width: 1800, height: 2880))
    #expect(Fommi.Picture.Resolution.hd.fitted(display.captureSize) == CGSize(width: 450, height: 720))
    #expect(display.matches(id: 2, frame: display.bounds))
    #expect(!display.matches(id: 1, frame: display.bounds))
    #expect(!display.matches(id: 2, frame: display.bounds.offsetBy(dx: 0, dy: 1)))
    #expect(display.point(x: 0, y: 0) == CGPoint(x: -900, y: -300))
    #expect(display.point(x: 1, y: 1) == CGPoint(x: -1, y: 1139))
    for x in [0.0, 0.5, 1] {
        let point = display.point(x: x, y: 1 - x)
        #expect(display.cursor(at: point) == CursorPosition(x: x, y: 1 - x))
    }
    #expect(display.cursor(at: .zero) == nil)
    let frame = CGRect(x: -900, y: -240, width: 900, height: 1440)
    let visible = CGRect(x: -850, y: -240, width: 850, height: 1416)
    #expect(display.visibleArea(frame: frame, visible: visible) == CGRect(x: -850, y: -276, width: 850, height: 1416))
    #expect(display.visibleArea(frame: frame, visible: primary.bounds) == nil)
}

@MainActor @Test func hostDisplaySelectionNeverFallsBackAfterReconfiguration() throws {
    let suite = "Fommi.test.display." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = Workspace(storage: defaults)
    host.updateDisplays([primary], singleScreen: true)
    #expect(host.sharedDisplay == primary)
    host.updateDisplays([primary, secondary])
    #expect(host.sharedDisplay == nil)
    host.selectDisplay(secondary)
    host.startingHost = true
    host.selectDisplay(primary)
    host.startingHost = false
    host.updateDisplays([primary, secondary])
    #expect(host.sharedDisplay == secondary)
    let moved = HostDisplay(id: secondary.id, name: secondary.name, isMain: false,
                            bounds: secondary.bounds.offsetBy(dx: 0, dy: 200), pixels: secondary.pixels,
                            rotation: secondary.rotation, modeID: secondary.modeID, serial: secondary.serial)
    host.updateDisplays([primary, moved])
    host.selectDisplay(secondary)
    #expect(host.sharedDisplay == nil)
    host.selectDisplay(moved)
    host.updateDisplays([])
    host.updateDisplays([primary], singleScreen: true)
    #expect(host.sharedDisplay == nil)
    let demo = Workspace(demoAt: .now)
    demo.updateDisplays([primary])
    #expect(demo.hostDisplays.isEmpty && demo.sharedDisplay == nil)
}

@MainActor @Test func hostDisplayRemovalRevokesPendingAndActiveSessions() async throws {
    for active in [false, true] {
        let pair = try LocalPair()
        defer { pair.finish() }
        let host = pair.host
        host.updateDisplays([primary, secondary])
        host.selectDisplay(secondary)
        host.service = pair.service
        try await pair.start()
        let request = try #require(host.incoming)
        if active {
            try await pair.grant(control: true)
            pair.screen.inject(.init(kind: .keyDown, code: 4))
            host.allowConnections(false)
        }
        host.selectDisplay(primary)
        #expect(host.sharedDisplay == secondary)
        host.updateDisplays([primary])
        pair.service.reply(request.id, allowControl: true)
        #expect(!host.host.accepting && host.incoming == nil && host.host.guests.isEmpty)
        #expect(host.sharedDisplay == nil && host.service == nil && pair.service.port == nil)
        #expect(pair.screen.held.keys.isEmpty && pair.screen.approvals == (active ? 1 : 0))
        try await waitFor { pair.client.session.target == nil }
    }
}

@MainActor @Test func secondaryDisplayRequiresApprovalEvenForTrustedDevices() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let store = try #require(pair.host.trustStore as? TestTrust)
    try await pair.start()
    let request = try #require(pair.host.incoming)
    pair.host.panel = .incoming
    pair.service.reply(request.id, allowControl: true, trust: true)
    pair.client.viewer?.confirm(try #require(pair.client.pairing).id)
    try await waitFor { pair.client.canvas }
    pair.client.disconnect()
    try await waitFor { pair.host.host.guests.isEmpty }
    pair.service.stopListening()
    pair.screen.supportsTrust = false
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let token = try #require(pair.client.session.begin(pair.record.id, preferences: Picture()))
    pair.client.startViewer(pair.record, token: token, port: try #require(pair.service.port))
    try await waitFor { pair.client.canvas || pair.host.incoming != nil || pair.client.session.problem != nil }
    #expect(!pair.client.canvas && pair.screen.approvals == 1)
    let next = try #require(pair.host.incoming)
    pair.host.panel = .incoming
    pair.service.reply(next.id, allowControl: true, trust: true)
    #expect(pair.host.host.guests.isEmpty && pair.screen.approvals == 1)
    #expect(store.devices.count == 1)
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
    let id = UUID()
    let reply = try Packet(type: .clipboardReply, clipboardID: id, clipboardText: bytes).encode()
    #expect(try Packet.parse(Data(reply.dropFirst(4))).clipboardText == bytes)
    for invalid in [Data(), Data([0]), Data([255]), bytes + Data([1])] {
        #expect(throws: Problem.incompatible) { try Packet(type: .clipboard, clipboardText: invalid).encode() }
        let data = try JSONEncoder().encode(Packet(type: .clipboardReply, clipboardID: id, clipboardText: invalid))
        #expect(throws: Problem.incompatible) { try Packet.parse(data) }
    }
    for invalid in [Packet(type: .clipboard), Packet(type: .hello, clipboardText: bytes),
                    Packet(type: .pull, acceptsClipboard: true), Packet(type: .clipboardResult),
                    Packet(type: .clipboardRead, clipboardID: id, clipboardText: bytes),
                    Packet(type: .clipboardReply, clipboardID: id, clipboardResult: .copied)] {
        let data = try JSONEncoder().encode(invalid)
        #expect(throws: Problem.incompatible) { try Packet.parse(data) }
    }
}

@Test func clipboardReadRejectsMisplacedFields() {
    for json in [#"{"type":"pull","sharesClipboard":true}"#,
                 #"{"type":"offer","sharesClipboard":false}"#,
                 #"{"type":"hello","clipboardID":"519D3710-778B-42A5-A557-20E57079D3A3"}"#,
                 #"{"type":"clipboardRead"}"#, #"{"type":"clipboardReply","clipboardText":"YQ=="}"#] {
        #expect(throws: Problem.incompatible) { try Packet.parse(Data(json.utf8)) }
    }
}

@MainActor @Test func switchingReleasesHeldInputAndRetiresTheOnlyWriter() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let client = pair.client
    let next = Computer(name: "Second", addresses: ["127.0.0.1"], kind: .mini)
    client.library.computers.append(next)
    pair.host.clipboardEnabled = true
    client.clipboardEnabled = true
    try await pair.start()
    try await pair.grant(control: true)
    let writer = try #require(client.viewer)
    let key = try #require(client.session.key)
    #expect(!client.newCopy(1, starting: true))
    client.session.focus()
    client.session.press(227)
    #expect(writer.send(.init(kind: .keyDown, code: 227)))
    #expect(writer.send(.init(kind: .down, x: 0.5, y: 0.5, code: 0)))
    try await waitFor { pair.screen.events.count == 2 }
    client.connect(next.id)
    let request = try #require(client.pendingSwitch)
    #expect(!client.session.focused && client.session.held.isEmpty)
    try await waitFor { pair.screen.held.keys.isEmpty && pair.screen.held.buttons.isEmpty }
    #expect(client.automaticClipboardSession == nil && !writer.sendClipboard("pending"))
    #expect(!client.sendControlKeys(RemoteInput.chord(41)))
    client.cancelSwitch(request)
    #expect(client.viewer === writer && client.automaticClipboardSession == key)
    #expect(client.sendControlKeys(RemoteInput.chord(41)))
    client.connect(next.id)
    client.confirmSwitch(try #require(client.pendingSwitch))
    #expect(client.viewer !== writer && client.session.pending == next.id && client.session.key != key)
    #expect(client.clipboardMarker == nil && client.session.media.frame == nil)
    #expect(!writer.sendClipboard("stale") && !writer.send(.init(kind: .text, text: "stale")))
    #expect(!client.sendControlKeys(RemoteInput.chord(41)))
    client.disconnect(.cancelled)
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(pair.screen.clipboard.isEmpty && pair.screen.events.count == 6)
}

@MainActor @Test func clipboardIsOffByDefault() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    #expect(!pair.host.clipboardEnabled && !pair.client.clipboardEnabled)
    #expect(!pair.host.host.sharesClipboard)
    try await pair.start()
    try await pair.grant(control: true)
    #expect(!pair.client.session.acceptsClipboard && pair.client.viewer?.sendClipboard("off") == false)
    pair.client.panel = .keyboard
    #expect(!pair.client.session.sharesClipboard && pair.client.viewer?.requestClipboard { _ in true } == false)
    #expect(pair.screen.clipboardReads == 0)
}

@MainActor @Test func clipboardReadRequiresOneLiveRequestAndIndependentConsent() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.host.sharesClipboard = true
    let text = "测试\nFommi 🚀"
    pair.screen.clipboardBytes = Data(text.utf8)
    try await pair.start()
    let viewer = try #require(pair.client.viewer)
    let session = pair.client.session
    var copies = 0
    func copy(_ value: String) -> Bool {
        copies += 1
        return value == text
    }
    #expect(!viewer.requestClipboard(copy: copy))
    try await pair.grant(control: true)
    #expect(session.sharesClipboard && !session.acceptsClipboard && !viewer.sendClipboard("off"))
    #expect(!viewer.requestClipboard(copy: copy))
    pair.client.panel = .keyboard
    #expect(pair.screen.clipboardReads == 0 && copies == 0)
    #expect(viewer.requestClipboard(copy: copy))
    #expect(!viewer.requestClipboard(copy: copy))
    try await waitFor { session.clipboardRead.id == nil }
    guard case .copied = session.clipboardRead else { Issue.record("Copy failed"); return }
    #expect(pair.screen.clipboardReads == 1 && copies == 1)
    pair.client.disconnect()
    #expect(!session.sharesClipboard && !viewer.requestClipboard(copy: copy))
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(!pair.host.host.sharesClipboard)
}

@MainActor @Test(arguments: [true, false])
func clipboardReadRefusesRevokedOrOversizedText(revoked: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.host.sharesClipboard = true
    pair.screen.clipboardBytes = Data((revoked ? "blocked" : String(repeating: "字", count: 1366)).utf8)
    try await pair.start()
    try await pair.grant(control: true)
    let viewer = try #require(pair.client.viewer)
    let session = pair.client.session
    pair.client.panel = .keyboard
    if revoked { pair.host.host.sharesClipboard = false }
    #expect(viewer.requestClipboard { _ in Issue.record("Unexpected clipboard write"); return false })
    try await waitFor { session.clipboardRead.id == nil }
    guard case .unavailable = session.clipboardRead else { Issue.record("Read accepted"); return }
    #expect(pair.screen.clipboardReads == (revoked ? 0 : 1) && session.canControl)
}

@MainActor @Test func clipboardReadDropsLateReplies() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.host.sharesClipboard = true
    pair.screen.clipboardBytes = Data("ignored".utf8)
    try await pair.start()
    try await pair.grant(control: true)
    let viewer = try #require(pair.client.viewer)
    pair.client.panel = .keyboard
    #expect(viewer.requestClipboard { _ in Issue.record("Late reply copied"); return false })
    pair.client.panel = nil
    pair.client.panel = .keyboard
    #expect(pair.client.session.clipboardRead.id == nil)
    // A late reply must not consume a subsequent request with a different ID.
    let id = UUID()
    pair.client.session.clipboardRead = .waiting(id, .now + .seconds(5)) { _ in
        Issue.record("Mismatched reply copied")
        return false
    }
    try await waitFor { pair.screen.clipboardReads == 1 }
    let captures = pair.screen.captures
    try await waitFor { pair.screen.captures > captures + 1 }
    #expect(pair.client.session.canControl && pair.client.session.clipboardRead.id == id)
    pair.client.session.blur()
    #expect(pair.client.session.clipboardRead.id == nil)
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
    #expect(!client.newCopy(11, starting: true))
    #expect(client.newCopy(12, starting: false))
    #expect(!client.newCopy(12, starting: false))
    // A copy from the Mac advances the baseline before iOS delivers its change notification.
    #expect(!client.newCopy(13, starting: true))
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

@MainActor @Test func systemAudioRequiresFreshHostConsentAndStopsWithSession() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let session = pair.client.session
    var engine = AVAudioEngine()
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    session.audioPlayer = SystemAudioPlayer {
        engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        return engine
    }
    try await pair.start()
    let viewer = try #require(pair.client.viewer)
    viewer.setAudio(true)
    #expect(session.audio == .off && pair.screen.audio == nil)
    try await pair.grant(control: false)
    #expect(session.audio == .off && !engine.isRunning)
    func request() async throws -> Fommi.Host.Guest.AudioRequest {
        viewer.setAudio(true)
        try await waitFor { pair.host.host.guests.first?.audio?.stream == session.audio.id && session.audio.id != nil }
        return try #require(pair.host.host.guests.first?.audio)
    }
    let denied = try await request()
    #expect(!denied.allowed && pair.screen.audio == nil)
    pair.service.answerAudio(denied.id, allow: false)
    try await waitFor { session.audio == .stopped }
    let pending = try await request()
    pair.service.answerAudio(denied.id, allow: true)
    #expect(pair.screen.audio == nil)
    pair.service.answerAudio(pending.id, allow: true)
    let feed = try #require(pair.screen.audio)
    #expect(session.audio == .waiting(pending.stream) && !engine.isRunning)
    feed.yield(try #require(try testAudioPCM(0.5, frames: 1440)))
    try await waitFor { session.audio == .receiving(pending.stream) }
    let output = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512))
    let status = try engine.renderOffline(512, to: output)
    #expect(status == .success && output.frameLength == 512)
    let samples = try #require(output.floatChannelData)
    #expect((0.45...0.55).contains(samples[0][256]))
    viewer.setAudio(false)
    #expect(!engine.isRunning && session.audio == .off)
    try await waitFor { pair.screen.audio == nil }
    let next = try await request()
    pair.service.answerAudio(next.id, allow: true)
    feed.yield(try #require(try testAudioPCM(1)))
    pair.screen.audio?.yield(try #require(try testAudioPCM(0)))
    try await waitFor { session.audio == .receiving(next.stream) }
    #expect(try engine.renderOffline(512, to: output) == .success)
    #expect(samples[0][256] == 0)
    pair.service.answerAudio(next.id, allow: false)
    try await waitFor { session.audio == .stopped }
    #expect(!engine.isRunning && pair.screen.audio == nil && session.phase == .connected)
    let final = try await request()
    pair.service.answerAudio(final.id, allow: true)
    pair.screen.audio?.yield(try #require(try testAudioPCM(1)))
    try await waitFor { engine.isRunning }
    pair.client.disconnect()
    #expect(session.audio == .unavailable && !engine.isRunning)
    try await waitFor { pair.screen.audio == nil && pair.host.host.guests.isEmpty }
}

@MainActor @Test func systemAudioApprovalBlocksRemoteInputAndRechecksScope() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: true)
    let viewer = try #require(pair.client.viewer)
    #expect(pair.screen.audio == nil)
    viewer.setAudio(true)
    try await waitFor { pair.host.host.guests.first?.audio != nil }
    let request = try #require(pair.host.host.guests.first?.audio)
    #expect(pair.client.sendControlKeys(RemoteInput.chord(40)))
    let before = pair.screen.captures
    try await waitFor { pair.screen.captures > before + 5 }
    #expect(pair.screen.events.isEmpty)
    viewer.setAudio(false)
    #expect(pair.client.sendControlKeys(RemoteInput.chord(41)))
    try await waitFor { pair.screen.events.count == 2 }
    #expect(pair.screen.events == RemoteInput.chord(41))
    viewer.setAudio(true)
    try await waitFor { pair.host.host.guests.first?.audio != nil }
    let retry = try #require(pair.host.host.guests.first?.audio)
    #expect(retry.id != request.id)
    pair.screen.screenAllowed = false
    pair.service.answerAudio(retry.id, allow: true)
    #expect(pair.screen.audio == nil)
    pair.service.permissionChanged()
    try await waitFor { pair.client.session.audio == .unavailable }
}

@MainActor @Test(arguments: [true, false])
func hostReviewProtectsBothClipboardDirections(audio: Bool) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.host.sharesClipboard = true
    pair.host.clipboardEnabled = true
    pair.screen.clipboardBytes = Data("local".utf8)
    try await pair.start()
    try await pair.grant(control: true)
    let viewer = try #require(pair.client.viewer)
    let session = pair.client.session
    if audio {
        viewer.setAudio(true)
        try await waitFor { pair.host.host.guests.first?.audio != nil }
    } else {
        try await waitFor { pair.host.guestFiles != nil }
        pair.host.panel = .guestFiles
    }
    session.focus()
    #expect(viewer.send(.init(kind: .text, text: "ignored during review")))
    pair.client.panel = .keyboard
    #expect(viewer.requestClipboard { _ in Issue.record("Read during host review"); return false })
    #expect(viewer.sendClipboard("remote"))
    try await waitFor { session.clipboardRead.id == nil && session.clipboardState != .sending }
    #expect(pair.screen.clipboardReads == 0 && pair.screen.clipboard.isEmpty)
    #expect(!pair.screen.events.contains { $0.kind == .text })
    #expect(session.clipboardState == .retry && session.canControl)
}

@MainActor @Test func systemAudioFailuresLeaveVideoConnected() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let session = pair.client.session
    session.audioPlayer = SystemAudioPlayer { throw Problem.rendering }
    try await pair.start()
    try await pair.grant(control: true)
    for captureFailure in [true, false] {
        pair.client.viewer?.setAudio(true)
        try await waitFor { pair.host.host.guests.first?.audio != nil }
        let request = try #require(pair.host.host.guests.first?.audio)
        pair.service.answerAudio(request.id, allow: true)
        let feed = try #require(pair.screen.audio)
        if captureFailure { feed.finish() }
        else { feed.yield(Data(count: 960)) }
        try await waitFor { session.audio == .stopped && pair.screen.audio == nil }
        let before = pair.screen.captures
        try await waitFor { pair.screen.captures > before }
        #expect(session.phase == .connected && session.canControl)
    }
}

@MainActor @Test func clipboardWritesRequireLiveControlAndHostConsent() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    let session = pair.client.session
    pair.host.clipboardEnabled = true
    try await pair.start()
    let viewer = try #require(pair.client.viewer)
    pair.client.clipboardEnabled = true
    #expect(!session.sharesClipboard)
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

private enum HostDenial {
    case beforeFrame, viewOnly, revoked, unadvertised, duplicate
}

@MainActor @Test(arguments: [
    (HostDenial.beforeFrame, [Packet.Kind.input, .clipboard, .clipboardRead, .filesReady, .audioRequest, .audioStop]),
    (.viewOnly, [.input, .clipboard, .clipboardRead, .filesReady]),
    (.revoked, [.input, .clipboard, .clipboardRead, .filesReady, .file, .audioRequest]),
    (.unadvertised, [.clipboard, .clipboardRead, .probe]),
    (.duplicate, [.filesReady, .audioRequest])
].flatMap { state, kinds in kinds.map { (state, $0) } })
private func hostRejectsOutOfScopeInputIndependentlyOfControllerUI(state: HostDenial, kind: Packet.Kind) async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.clipboardEnabled = kind == .clipboard && state != .unadvertised
    pair.host.host.sharesClipboard = kind == .clipboardRead && state != .unadvertised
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
    let control = state != .viewOnly
    pair.service.reply(request.id, allowControl: control)
    let grant = try await client.read()
    #expect(grant.control == control)
    if state != .beforeFrame {
        client.send(.init(type: .pull, picture: Picture()))
        let frame = try await client.read()
        _ = try await client.readImage(frame)
        let applied = try #require(frame.picture)
        #expect(offer.video == nil && frame.parameters == nil)
        #expect(offer.choices?.contains(applied) == true)
    }
    if kind == .file || (kind == .filesReady && state == .duplicate) {
        client.send(.init(type: .filesReady))
        try await waitFor { pair.host.guestFiles != nil }
    } else if kind == .audioRequest && state == .duplicate {
        client.send(.init(type: kind, audioID: UUID()))
        try await waitFor { pair.host.host.guests.first?.audio != nil }
    }
    if state == .revoked { pair.screen.inputAllowed = false }
    let packet: Packet
    switch kind {
    case .clipboardRead: packet = .init(type: kind, clipboardID: UUID())
    case .clipboard: packet = .init(type: kind, clipboardText: Data("test".utf8))
    case .filesReady: packet = .init(type: kind)
    case .file: packet = .init(type: kind, file: .init(id: UUID(), action: .offer(name: "test", count: 1)))
    case .audioRequest, .audioStop: packet = .init(type: kind, audioID: UUID())
    case .probe: packet = .init(type: kind, probe: UUID())
    case .input: packet = .init(type: kind, input: RemoteInput(kind: .keyDown, code: 4))
    default: Issue.record("Missing packet fixture"); return
    }
    _ = try packet.encode()
    client.send(packet)
    // The host's idle timeout must not count as rejecting this packet.
    try await waitFor({ pair.host.host.guests.isEmpty }, seconds: 1)
    #expect(pair.screen.events.isEmpty && pair.screen.held.keys.isEmpty && pair.screen.clipboard.isEmpty)
    #expect(pair.screen.clipboardReads == 0)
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
    pair.client.streamQuality = .detail
    try await waitFor { session.picture.applied?.resolution == .r1600x900 }
    #expect(session.picture.requested == Picture() && session.media.frame?.width == 1600)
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

@MainActor @Test func fileTransferRequiresControlAndKeepsFramesMoving() async throws {
    let pair = try LocalPair()
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let folder = root.appending(path: "inbox")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { pair.finish(); try? FileManager.default.removeItem(at: root) }
    try await pair.start()
    let client = pair.client
    #expect(client.session.files == nil && pair.host.guestFiles == nil)
    try await pair.grant(control: true)
    try await waitFor { pair.host.guestFiles != nil }
    let host = try #require(pair.host.guestFiles)
    let controller = try #require(client.session.files)
    let source = root.appending(path: "测试.bin")
    let target = folder.appending(path: source.lastPathComponent)
    let payload = Data(repeating: 255, count: 128 * 1024 + 7)
    try payload.write(to: source)
    controller.pick(source, selection: controller.selection)
    try await waitFor { host.phase == .incoming }
    #expect(host.name == source.lastPathComponent && host.count == payload.count)
    #expect(controller.phase == .waiting && !FileManager.default.fileExists(atPath: target.path))
    host.cancel()
    try await waitFor { controller.phase == .cancelled }

    client.session.focus()
    client.viewer?.send(.init(kind: .keyDown, code: 4))
    try await waitFor { pair.screen.held.keys.contains(4) }
    pair.host.panel = .guestFiles
    #expect(pair.screen.held.keys.isEmpty)
    client.viewer?.send(.init(kind: .text, text: "blocked"))
    controller.pick(source, selection: controller.selection)
    try await waitFor { host.phase == .incoming }
    #expect(!pair.screen.events.contains { $0.text == "blocked" })
    host.pick(folder, selection: host.selection)
    try await waitFor { host.offset > 0 }
    let frames = pair.screen.captures
    pair.host.panel = nil
    client.viewer?.send(.init(kind: .text, text: "live"))
    try await waitFor { controller.phase == .sent }
    #expect(pair.screen.captures > frames && pair.screen.events.contains { $0.text == "live" })
    #expect(host.phase == .saved && client.session.canControl)
    #expect(try Data(contentsOf: target) == payload)

    try Data([7]).write(to: source)
    controller.pick(source, selection: controller.selection)
    try await waitFor { host.phase == .incoming }
    host.pick(folder, selection: host.selection)
    try await waitFor { controller.phase == .failed }
    #expect(host.phase == .exists && client.session.canControl)
    #expect(try Data(contentsOf: target) == payload)

    let empty = root.appending(path: "empty")
    try Data().write(to: empty)
    host.pick(empty, selection: host.selection)
    try await waitFor { controller.phase == .incoming }
    controller.pick(folder, selection: controller.selection)
    try await waitFor { host.phase == .sent }
    #expect(try Data(contentsOf: folder.appending(path: "empty")).isEmpty)

    host.pick(target, selection: host.selection)
    try await waitFor { controller.phase == .incoming }
    controller.pick(root, selection: controller.selection)
    try await waitFor { controller.offset > 0 }
    host.cancel()
    try await waitFor { controller.phase == .cancelled }
    #expect(try Data(contentsOf: source) == Data([7]))
    host.pick(target, selection: host.selection)
    try await waitFor { controller.phase == .incoming }
    let pending = controller.selection
    client.disconnect()
    controller.pick(folder, selection: pending)
    try await waitFor { pair.host.guestFiles == nil }
    #expect(client.session.files == nil && !host.busy && !controller.busy)
}

@MainActor @Test func stoppingViewerClosesPendingTransfersImmediately() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.host.host.sharesClipboard = true
    try await pair.start()
    try await pair.grant(control: true)
    let client = pair.client
    let files = try #require(client.session.files)
    files.receive(.init(id: UUID(), action: .offer(name: "pending", count: 2)))
    try #require(files.busy)
    client.panel = .files
    client.viewer?.stop()
    #expect(!files.busy && client.session.files == nil && client.panel == nil)
    #expect(!client.session.sharesClipboard)
}

@MainActor @Test func fileTransferUnavailableForViewOnly() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    try await pair.start()
    try await pair.grant(control: false)
    #expect(pair.client.session.files == nil && pair.host.guestFiles == nil)
}

@MainActor @Test func fileTransferWaitsForControllerOptIn() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    let port = try #require(pair.service.port)
    let link = try Link(address: "127.0.0.1", port: port, device: DeviceIdentity())
    defer { link.close() }
    _ = try await link.start()
    link.send(.init(type: .hello))
    let offer = try await link.read()
    #expect(offer.acceptsFiles == true)
    pair.service.reply(try #require(pair.host.incoming?.id), allowControl: true)
    #expect(try await link.read().control == true)
    for _ in 0..<2 {
        link.send(.init(type: .pull, picture: Picture()))
        let frame = try await link.read()
        _ = try await link.readImage(frame)
        #expect(pair.host.guestFiles == nil)
    }
    let message = FileMessage(id: UUID(), action: .offer(name: "unnegotiated", count: 1))
    link.send(.init(type: .file, file: message))
    try await waitFor { pair.host.host.guests.isEmpty }
    #expect(pair.host.guestFiles == nil)
}

@MainActor @Test func hostInteractionDenialMatrix() {
    for (control, frame, scope, files, audio, authorized, input, release) in [
        (false, true, true, false, false, false, false, false),
        (true, false, true, false, false, false, false, false),
        (true, true, false, false, false, false, false, false),
        (true, true, true, true, false, true, false, true),
        (true, true, true, false, true, true, false, false),
        (true, true, true, true, true, true, false, false),
        (true, true, true, false, false, true, true, true)
    ] {
        let access = HostService.Interaction(canControl: control, sentFrame: frame, validScope: scope,
                                             reviewingFiles: files, pendingAudio: audio)
        #expect(access.authorized == authorized)
        #expect(access.canInteract == input)
        #expect(access.canRelease == release)
    }
}

@MainActor @Test func missingStillEndsOnlyOneSessionBeforeStoppingListener() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.screen.frameSource = { _, _ in throw MissingScreenSample() }
    for attempt in 1...3 {
        try await pair.start()
        let request = try #require(pair.host.incoming)
        let verification = try #require(pair.client.pairing)
        pair.service.reply(request.id, allowControl: true)
        pair.client.viewer?.confirm(verification.id)
        try await waitFor { pair.screen.captures == attempt && pair.host.host.guests.isEmpty }
        #expect(pair.host.host.listening == (attempt != 2))
        pair.client.disconnect()
    }
}

@MainActor @Test func rapidListenerTransitionsKeepOnlyTheLastStart() async throws {
    let pair = try LocalPair()
    defer { pair.finish() }
    pair.service.start()
    try await waitFor { pair.service.port != nil }
    for _ in 0..<3 {
        pair.service.stopListening()
        #expect(!pair.host.host.listening && pair.service.port == nil)
        pair.service.start()
    }
    try await waitFor { pair.service.port != nil && pair.host.host.accepting }
    #expect(!pair.host.startingHost && !pair.host.host.accountOnly)
}
