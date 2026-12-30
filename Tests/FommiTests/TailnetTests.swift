import Foundation
import Testing
@testable import Fommi

private let localStatus = Data("""
{"BackendState":"Running","CurrentTailnet":{"StableID":"net1","Name":"example.test"},
 "Self":{"ID":"self","UserID":2,"HostName":"Me","OS":"macOS","Online":true,"TailscaleIPs":["100.65.0.1"]},
 "User":{"2":{"LoginName":"example@example.test"}},
 "Peer":{"p":{"ID":"work","HostName":"Desktop","OS":"Windows","Online":true,
              "TailscaleIPs":["10.0.0.1","fd7a:115c:a1e0::5","100.65.0.2"]},
         "q":{"ID":"phone","HostName":"Phone","OS":"iOS","Online":true},
         "r":{"ID":"away","HostName":"Away","OS":"macOS","Online":false,"TailscaleIPs":["100.65.0.3"]}}}
""".utf8)

@Test func tailnetListsVisibleDevicesWithoutInferringTrust() throws {
    let view = try TailnetSnapshot.client(localStatus)
    #expect(view.devices.count == 4)
    #expect(view.devices.first?.isLocal == true)
    #expect(view.devices.compactMap(\.endpoint) == ["100.65.0.2"])
    #expect(view.binding == "local:net1:2")
    for value in ["example.test", "http://100.65.2.1", "192.168.1.2", "127.0.0.1", "100.63.0.1",
                  "100.128.0.1", "100.100.100.100", "fe80::1%en0", "fd7a:115c:a1e0::53", "::ffff:100.70.0.1"] {
        #expect(TailnetDevice.address(value) == nil)
    }
    #expect(TailnetDevice.address("fd7a:115c:a1e0::5") != nil)
    #expect(throws: (any Error).self) { try TailnetSnapshot.client(Data(#"{"BackendState":"Stopped"}"#.utf8)) }
}

@Test func tailnetRequestsOnlyReadAccessAndPreservesUnknownState() async throws {
    let credential = TailnetCredential(clientID: "client1", secret: "tskey-client-" + "example+test")
    let view = try await TailnetAPI.directory(credential) { request in
        if request.url == TailnetAPI.tokenURL {
            #expect(request.httpMethod == "POST")
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(body.contains("scope=devices%3Acore%3Aread"))
            #expect(body.contains("example%2Btest"))
            return Data(#"{"access_token":"example","token_type":"Bearer","scope":"devices:core:read"}"#.utf8)
        }
        #expect(request.url?.absoluteString == "https://api.tailscale.com/api/v2/tailnet/-/devices?fields=all")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer example")
        #expect(request.httpBody == nil)
        return Data("""
        {"devices":[{"id":"7","nodeId":"node","os":"macOS","addresses":["100.65.4.1"],"lastSeen":"2026-01-01T00:00:00Z"},
                    {"nodeId":"no","os":"windows","addresses":["100.65.4.2"],"authorized":false,"connectedToControl":true}]}
        """.utf8)
    }
    #expect(view.devices.count == 2)
    #expect(view.devices.first { $0.id == "node" }?.online == nil)
    #expect(view.devices.compactMap(\.endpoint) == ["100.65.4.1"])
    for code in [302, 401, 403, 429, 500] { #expect(throws: (any Error).self) { try TailnetAPI.validate(code) } }
    for invalid in [#"{"devices":[{"id":"a"},{"id":"a"}]}"#, #"{"devices":[],"nextPageToken":"more"}"#] {
        #expect(throws: (any Error).self) { try TailnetSnapshot.api(Data(invalid.utf8), clientID: "client1") }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FOMMI_CHECK_TAILSCALE"] == "1"))
func tailnetReadsInstalledClientWithoutPrintingPersonalData() async throws {
    let result = try await TailnetClient.directory()
    let localCount = result.devices.filter(\.isLocal).count
    #expect(localCount == 1)
    print("Local Tailscale devices including self:", result.devices.count)
    await #expect(throws: CancellationError.self) {
        try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try await TailnetClient.directory()
        }.value
    }
}

private actor TestDirectory: TailnetSecrets {
    var secret: TailnetCredential?
    var data = localStatus
    var reads = 0
    func changeAccount() { data = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "net1", with: "net2").utf8) }
    func tailnetCredential() -> TailnetCredential? { secret }
    func storeTailnet(_ credential: TailnetCredential?) { secret = credential }
    func load(_ credential: TailnetCredential?) throws -> TailnetSnapshot {
        reads += 1
        if let credential {
            return try TailnetSnapshot.api(Data(#"{"devices":[]}"#.utf8), clientID: credential.clientID)
        }
        return try TailnetSnapshot.client(data)
    }
}

@MainActor @Test func tailnetNeverBindsDemoAndDoesNotPutCredentialsInDefaults() async throws {
    let suite = "dev.terrytan.Fommi.tailnet." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let fake = TestDirectory()
    let demo = Workspace(demoAt: .now)
    #expect(!demo.sections.contains(.tailscale))
    demo.navigate(.tailscale)
    #expect(demo.section == .recent)
    let isolated = TailnetDirectory(store: nil, secrets: fake, read: { try await fake.load($0) })
    await isolated.bind()
    let reads = await fake.reads
    #expect(reads == 0 && isolated.binding == nil)
    let credential = TailnetCredential(clientID: "example", secret: "tskey-client-" + "local-test")
    let active = TailnetDirectory(store: store, secrets: fake, read: { try await fake.load($0) })
    await active.bind(credential)
    #expect(active.snapshot?.devices.isEmpty == true)
    let values = try #require(store.persistentDomain(forName: suite))
    #expect(values.count == 1 && !String(describing: values).contains(credential.secret))
    let restored = TailnetDirectory(store: store, secrets: fake, read: { try await fake.load($0) })
    await restored.refresh()
    #expect(restored.binding == active.binding && restored.snapshot != nil)
    // A read can finish after navigation or backgrounding clears the directory.
    let (started, signal) = AsyncStream.makeStream(of: Void.self)
    let (resume, finish) = AsyncStream.makeStream(of: Void.self)
    let delayed = TailnetDirectory(store: store, secrets: fake, read: { credential in
        signal.finish()
        for await _ in resume {}
        return try await fake.load(credential)
    })
    let read = Task { await delayed.refresh() }
    for await _ in started {}
    delayed.clear()
    finish.finish()
    await read.value
    #expect(delayed.snapshot == nil && delayed.error == nil && !delayed.busy)
    await restored.unlink()
    let removed = await fake.secret == nil
    #expect(removed && restored.binding == nil && restored.snapshot == nil)
}

@MainActor @Test func tailnetFollowsTheAppKitWindowAndSidebar() throws {
    let suite = "dev.terrytan.Fommi.window." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: store)
    model.endSetup()
    let page = TailnetPage(model: model)
    for destination in [SectionID.recent, .settings, .favorites] {
        model.navigate(destination)
        #expect(!page.visible)
        model.navigate(.tailscale)
        #expect(page.visible)
        model.windowPresented = false
        #expect(!page.visible)
        model.windowPresented = true
        #expect(page.visible)
    }
}

@MainActor @Test func tailnetReturnDuringRefreshReloadsTheDirectory() async throws {
    let suite = "dev.terrytan.Fommi.return." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let fake = TestDirectory()
    let original = TailnetDirectory(store: store, secrets: fake, read: { try await fake.load($0) })
    await original.bind()
    let devices = try #require(original.snapshot?.devices)
    let (started, signal) = AsyncStream.makeStream(of: Void.self)
    let (resume, finish) = AsyncStream.makeStream(of: Void.self)
    let directory = TailnetDirectory(store: store, secrets: fake, read: { credential in
        let result = try await fake.load(credential)
        signal.finish()
        for await _ in resume {}
        return result
    })
    let first = Task { await directory.refresh() }
    for await _ in started {}
    directory.clear()
    #expect(directory.busy && directory.snapshot == nil)
    // Re-enter before the previous page's read has returned to the main actor.
    Task { @MainActor in finish.finish() }
    await directory.refresh()
    await first.value
    #expect(await fake.reads == 3)
    #expect(directory.snapshot?.devices == devices)
    #expect(directory.error == nil && !directory.busy)
}

@MainActor @Test func tailnetRefreshRejectsOtherAccountsAndNeverAutoConnects() async throws {
    let suite = "dev.terrytan.Fommi.directory." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: storage)
    model.pairingStore = try TemporaryVault()
    model.endSetup()
    model.navigate(.tailscale)
    let fake = TestDirectory()
    let dir = TailnetDirectory(store: storage, secrets: fake, read: { try await fake.load($0) })
    await dir.bind()
    let devices = try #require(dir.snapshot?.devices)
    let desktop = try #require(devices.first { $0.id == "work" })
    let certificate = try DeviceIdentity().credentials().fingerprint
    var attempts = 0
    func check(_ address: String, _ pin: Fingerprint?) throws -> HostAvailability {
        attempts += 1
        #expect(address == "100.65.0.2" && pin == nil)
        return HostAvailability(peer: certificate, control: true, expires: .now + .seconds(30))
    }
    await dir.act(on: desktop, in: model, connect: true, check: check)
    #expect(attempts == 0 && model.session.target == nil)
    for row in devices { await dir.act(on: row, in: model, connect: false, check: check) }
    #expect(attempts == 1 && dir.fresh(desktop)?.control == true)
    #expect(dir.fresh(desktop, at: .now + .seconds(31)) == nil)
    #expect(model.library.computers.isEmpty && model.pins.isEmpty && model.session.target == nil)
    let saved = Computer(name: "Saved", addresses: ["fd7a:115c:a1e0:0:0:0:0:5"], kind: .pc)
    model.library.computers.append(saved)
    try await model.pairingStore.remember(certificate, for: saved.id)
    let other = try DeviceIdentity().credentials().fingerprint
    await dir.act(on: desktop, in: model, connect: false) { address, expected in
        #expect(address == "100.65.0.2")
        #expect(expected == certificate)
        return HostAvailability(peer: other, control: true, expires: .now + .seconds(30))
    }
    #expect(model.pins[saved.id] == certificate)
    #expect(dir.fresh(desktop) == nil)
    guard case .failed(.changedPeer) = dir.outcomes[desktop.id] else {
        Issue.record("A previously pinned IPv6 route must protect the preferred IPv4 route")
        return
    }
    await dir.act(on: desktop, in: model, connect: false) { _, expected in
        #expect(expected == certificate)
        return HostAvailability(peer: certificate, control: true, expires: .now + .seconds(30))
    }
    #expect(dir.fresh(desktop) != nil)
    await fake.changeAccount()
    await dir.act(on: desktop, in: model, connect: true, check: check)
    #expect(dir.snapshot == nil && dir.error == .changed && dir.fresh(desktop) == nil)
    #expect(model.library.computers == [saved] && attempts == 1 && model.session.target == nil)
}

@Test func tailnetStatusPacketsCannotCarryInputOrMedia() throws {
    for packet in [Packet(type: .availability, input: RemoteInput(kind: .release)),
                   Packet(type: .availability, control: true), Packet(type: .availabilityReply),
                   Packet(type: .availabilityReply, control: true, ticket: Data([1]))] {
        #expect(throws: Problem.incompatible) { try packet.encode() }
    }
    let raw = Data(#"{"type":"availability","picture":null,"control":true}"#.utf8)
    #expect(throws: Problem.incompatible) { try Packet.parse(raw) }
}
