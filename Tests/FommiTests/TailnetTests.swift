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

@Test func tailnetDoesNotRepeatTheAccountAsTheNetworkName() throws {
    let sameName = String(decoding: localStatus, as: UTF8.self)
        .replacingOccurrences(of: #""Name":"example.test""#, with: #""Name":"example@example.test""#)
    let mobile = try TailnetSnapshot.client(Data(sameName.utf8), embedded: true)
    #expect(mobile.account == "example@example.test")
    #expect(try TailnetSnapshot.client(localStatus).account == "example@example.test · example.test")
}

@Test func tailnetListsVisibleDevicesWithoutInferringTrust() throws {
    let view = try TailnetSnapshot.client(localStatus)
    let groups = view.groups(matching: "")
    #expect(groups.computers.map(\.id) == ["work", "away"])
    #expect(groups.others.map(\.id) == ["self", "phone"])
    #expect(view.groups(matching: "  WINDOWS ").computers.map(\.id) == ["work"])
    #expect(view.groups(matching: "fd7a:").computers.map(\.id) == ["work"])
    #expect(view.groups(matching: "example@").others.map(\.id) == ["self"])
    #expect(view.groups(matching: "Away").computers.first?.endpoint == nil)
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
    func changeAddress() { data = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "::5", with: "::6").utf8) }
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

private let ownStatus = Data(String(decoding: localStatus, as: UTF8.self)
    .replacingOccurrences(of: #""ID":"work""#, with: #""ID":"work","UserID":2,"InNetworkMap":true,"InEngine":true,"PublicKey":"fixture""#).utf8)

@MainActor @Test func tailnetOwnComputerCanRetryFromConnectWithoutASeparateCheck() async throws {
    let suite = "Fommi.test.own." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    let model = Workspace(storage: storage)
    defer { model.shutdown(); storage.removePersistentDomain(forName: suite) }
    model.pairingStore = try TemporaryVault()
    model.endSetup()
    model.navigate(.tailscale)
    let directory = TailnetDirectory(store: storage, read: { _ in try TailnetSnapshot.client(ownStatus) })
    await directory.bind()
    let desktop = try #require(directory.snapshot?.devices.first { $0.id == "work" })
    var checks = 0
    for _ in 0..<2 {
        await directory.act(on: desktop, in: model, connect: true) { _, _ in
            checks += 1
            throw Problem.busy
        }
    }
    #expect(checks == 2)
    #expect(model.library.computers.isEmpty && model.session.target == nil)
}

@Test func tailnetAccountNeedsAnExactLiveOwnerAndSocket() throws {
    let view = try TailnetSnapshot.client(ownStatus)
    let response = #"{"Node":{"StableID":"work","User":2,"Key":"fixture","Online":true,"MachineAuthorized":true,"Addresses":["100.65.0.2/32"]},"UserProfile":{"ID":2}}"#
    func matches(_ text: String, _ snapshot: TailnetSnapshot = view, binding: String = "local:net1:2") -> Bool {
        TailnetClient.matches(Data(text.utf8), in: snapshot, binding: binding, local: "100.65.0.1", remote: "100.65.0.2")
    }
    #expect(try TailnetClient.localAddresses(view, binding: view.binding).contains("100.65.0.1"))
    #expect(throws: Problem.cannotListen) { try TailnetClient.localAddresses(view, binding: "local:other:2") }
    #expect(matches(response))
    for local in ["192.0.2.1", "100.65.0.3"] {
        #expect(!TailnetClient.matches(Data(response.utf8), in: view, binding: "local:net1:2",
                                      local: local, remote: "100.65.0.2"))
    }
    let omitted = response.replacingOccurrences(of: #""MachineAuthorized":true,"#, with: "")
    #expect(matches(omitted))
    #expect(!matches(omitted.replacingOccurrences(of: "fixture", with: "different")))
    #expect(!matches(omitted.replacingOccurrences(of: #""Online":true"#, with: #""Online":true,"Expired":true"#)))
    for flag in ["InNetworkMap", "InEngine"] {
        let stale = String(decoding: ownStatus, as: UTF8.self)
            .replacingOccurrences(of: "\"\(flag)\":true", with: "\"\(flag)\":false")
        #expect(!matches(omitted, try TailnetSnapshot.client(Data(stale.utf8))))
    }
    #expect(!matches(response, binding: "local:other:2"))
    #expect(!matches(response.replacingOccurrences(of: "work", with: "other")))
    #expect(!matches(response.replacingOccurrences(of: "100.65.0.2", with: "100.65.0.3")))
    #expect(!matches(response.replacingOccurrences(of: #""User":2"#, with: #""User":3"#)))
    #expect(!matches(response.replacingOccurrences(of: #""ID":2"#, with: #""ID":3"#)))
    #expect(!matches(response.replacingOccurrences(of: #""User":2"#, with: #""User":2,"Tags":["tag:shared"]"#)))
    #expect(!matches(response.replacingOccurrences(of: #""MachineAuthorized":true"#, with: #""MachineAuthorized":false"#)))
    for field in [#""UserID":3"#, #""UserID":2,"Tags":["tag:shared"]"#, #""UserID":2,"Expired":true"#,
                  #""UserID":2,"ShareeNode":true"#] {
        let changed = String(decoding: ownStatus, as: UTF8.self)
            .replacingOccurrences(of: #""work","UserID":2"#, with: #""work","# + field)
        #expect(!matches(response, try TailnetSnapshot.client(Data(changed.utf8))))
    }
}

@MainActor @Test(arguments: [false, true])
func tailnetAccountAdmissionIsScopedToTheLiveConnection(input: Bool) async throws {
    let suite = "Fommi.test.account." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    storage.set("local:net1:2", forKey: "Fommi.tailnet.binding.v1")
    let model = Workspace(storage: storage)
    defer { model.shutdown(); storage.removePersistentDomain(forName: suite) }
    model.library.roles.host = true
    model.endSetup()
    model.pairingStore = try TemporaryVault()
    model.trustStore = TestTrust()
    let main = HostDisplay(id: 1, name: "Main", isMain: true, bounds: .zero, pixels: .zero,
                           rotation: 0, modeID: 1, serial: 1)
    model.updateDisplays([main], singleScreen: true)
    model.host.permissions[.screen] = .available
    let screen = TestDesktop()
    screen.inputAllowed = input
    let client = try DeviceIdentity()
    var checks = 0
    let service = HostService(model: model, desktop: screen, loopbackOnly: true) { _, binding in
        checks += 1
        return checks > 1 && binding == "local:net1:2"
    }
    model.service = service
    service.start(accountOnly: true)
    #expect(model.startingHost)
    model.allowAccountAccess = false
    model.updateAccountSharing()
    #expect(!model.startingHost && !model.host.listening)
    model.allowAccountAccess = true
    service.start(accountOnly: true)
    try await waitFor { model.host.accountOnly }
    #expect(model.updateBlocker == nil && !model.canToggleDemo)
    let port = try #require(service.port)
    service.start()
    #expect(model.host.accepting && !model.host.accountOnly && service.port == port)
    #expect(model.updateBlocker != nil)
    var releases = 0
    service.setKeepAwake(true) { { releases += 1 } }
    model.allowConnections(false)
    try #require(model.host.accountOnly && !model.host.accepting && service.port == port)
    #expect(model.sharingPower.active && releases == 0)
    service.start()
    #expect(model.host.accepting && model.sharingPower.active && releases == 0)
    model.allowConnections(false)
    #expect(model.updateBlocker == nil)
    func request() async throws -> Link {
        let link = try Link(address: "127.0.0.1", port: port, device: client)
        _ = try await link.start()
        try await waitFor { model.updateBlocker != nil }
        link.send(Packet(type: .hello, trust: true))
        return link
    }
    let denied = try await request()
    defer { denied.close() }
    await #expect(throws: (any Error).self) { _ = try await denied.read() }
    #expect(!model.host.accepting && model.incoming == nil && screen.approvals == 0)
    try await waitFor { model.updateBlocker == nil }
    let accepted = try await request()
    defer { accepted.close() }
    let offer = try await accepted.read()
    let grant = try await accepted.read()
    #expect(offer.type == .offer && offer.trust == true && grant.type == .grant && grant.control == input)
    #expect(model.updateBlocker != nil)
    #expect(model.incoming == nil && model.trustedDevices.isEmpty && screen.captures == 0)
    if input {
        model.suspendSessions(for: SharingInterruption.screenLocked)
        #expect(model.sharingInterruption == .lock && !model.host.listening && model.host.guests.isEmpty)
    }
    model.allowAccountAccess = false
    model.updateAccountSharing()
    #expect(!model.sharingPower.active && releases == 1)
    #expect(model.host.guests.isEmpty && !model.host.listening && service.port == nil)
    #expect(!Workspace(storage: storage).allowAccountAccess)
}

@MainActor @Test func tailnetChecksOnlyCurrentAddressesAndStopsOnDenial() async throws {
    let suite = "dev.terrytan.Fommi.routes." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: storage)
    model.pairingStore = try TemporaryVault()
    model.endSetup()
    model.navigate(.tailscale)
    let fake = TestDirectory()
    let dir = TailnetDirectory(store: storage, secrets: fake, read: { try await fake.load($0) })
    await dir.bind()
    let desktop = try #require(dir.snapshot?.devices.first { $0.id == "work" })
    let pin = try DeviceIdentity().credentials().fingerprint
    var attempts = [String]()
    await dir.act(on: desktop, in: model, connect: false) { address, _ in
        attempts.append(address)
        if address == desktop.endpoint { throw Problem.timeout }
        return HostAvailability(address: address, peer: pin, control: false, expires: .now + .seconds(30))
    }
    #expect(attempts == desktop.addresses)
    #expect(dir.fresh(desktop)?.peer == pin)
    #expect(dir.fresh(desktop)?.address == desktop.addresses.last)
    for failure in [Problem.changedPeer, .identity, .refused, .localNetwork, .incompatible, .busy, .cancelled] {
        attempts = []
        await dir.act(on: desktop, in: model, connect: false) { address, _ in
            attempts.append(address)
            throw failure
        }
        #expect(attempts == [desktop.addresses[0]] && dir.fresh(desktop) == nil)
        guard case .failed(failure) = dir.outcomes[desktop.id] else {
            Issue.record("Lost terminal failure")
            return
        }
    }
    attempts = []
    await dir.act(on: desktop, in: model, connect: false) { address, _ in
        attempts.append(address)
        dir.clear()
        throw Problem.noRoute
    }
    #expect(attempts.count == 1 && dir.outcomes.isEmpty && !dir.busy)
    await dir.refresh()
    await dir.act(on: desktop, in: model, connect: false) { address, _ in
        HostAvailability(address: address, peer: pin, control: true, expires: .now)
    }
    #expect(dir.fresh(desktop) == nil && dir.outcomes.isEmpty)
    await dir.act(on: desktop, in: model, connect: false) { address, _ in
        HostAvailability(address: address, peer: pin, control: true, expires: .now + .seconds(30))
    }
    await fake.changeAddress()
    await dir.act(on: desktop, in: model, connect: true)
    #expect(dir.error == .changed && dir.fresh(desktop) == nil)
    #expect(model.library.computers.isEmpty && model.session.target == nil)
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
        return HostAvailability(address: address, peer: certificate, control: true, expires: .now + .seconds(30))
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
        return HostAvailability(address: address, peer: other, control: true, expires: .now + .seconds(30))
    }
    #expect(model.pins[saved.id] == certificate)
    #expect(dir.fresh(desktop) == nil)
    guard case .failed(.changedPeer) = dir.outcomes[desktop.id] else {
        Issue.record("A previously pinned IPv6 route must protect the preferred IPv4 route")
        return
    }
    await dir.act(on: desktop, in: model, connect: false) { address, expected in
        #expect(expected == certificate)
        return HostAvailability(address: address, peer: certificate, control: true, expires: .now + .seconds(30))
    }
    #expect(dir.fresh(desktop) != nil)
    await fake.changeAccount()
    await dir.act(on: desktop, in: model, connect: true, check: check)
    #expect(dir.snapshot == nil && dir.error == .changed && dir.fresh(desktop) == nil)
    #expect(model.library.computers == [saved] && attempts == 1 && model.session.target == nil)
}

private actor TestNode: TailnetNode {
    private var states: [Data]
    private(set) var reads = 0
    private(set) var forgotten = false
    private(set) var stops = 0
    var failDelete = false
    init(_ states: [Data]) { self.states = states }
    func change(_ status: Data) { states = [status] }
    func status() throws -> Data {
        reads += 1
        guard let first = states.first else { throw TailnetError.network }
        if states.count > 1 { states.removeFirst() }
        return first
    }
    func blockDelete(_ blocked: Bool) { failDelete = blocked }
    func stop(forget: Bool) throws {
        stops += 1
        if forget && failDelete { throw TailnetError.keychain }
        forgotten = forget
    }
    func relay(binding: String, peer: String, address: String, ticket: Data) throws -> UInt16 {
        #expect(binding == "embedded:net1:2:self" && peer == "work")
        #expect(address == "100.65.0.2" && ticket.count == 32)
        return 12001
    }
}

private func loginStatus(_ url: String) throws -> Data {
    try JSONEncoder().encode(["BackendState":"NeedsLogin", "AuthURL":url])
}

@Test func tailnetNodeOnlyPresentsDeviceSignIn() throws {
    for url in ["http://login.tailscale.com/a/abc", "https://login.tailscale.com.example.test/a/abc",
                "https://login.tailscale.com/admin", "https://a@login.tailscale.com/a/test",
                "https://login.tailscale.com/a/code?next=sample", "https://login.tailscale.com:8443/a/t",
                "https://login.tailscale.com/a/%2e%2e", "https://login.tailscale.com/a/test#fragment"] {
        let data = try loginStatus(url)
        #expect(throws: TailnetError.authorizationFailed) { try NodeStatus.decode(data) }
    }
    let start = try NodeStatus.decode(Data(#"{"BackendState":"Starting"}"#.utf8))
    guard case .starting = start else { Issue.record("Expected startup"); return }
}

@MainActor @Test func tailnetEmbeddedSignInRestoresOnlyTheBoundDevice() async throws {
    let suite = "dev.terrytan.Fommi.node." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let link = "https://login.tailscale.com/a/fixture"
    let node = TestNode([try loginStatus(link), localStatus])
    let vault = TestDirectory()
    let demo = TailnetDirectory(store: nil, secrets: vault, node: node)
    await demo.signIn { _ in Issue.record("Demo opened a browser") }
    #expect(await node.reads == 0)
    let dir = TailnetDirectory(store: store, secrets: vault, node: node)
    var urls: [String] = []
    await dir.signIn { urls.append($0.absoluteString) }
    #expect(urls == [link] && dir.embedded && !dir.signingIn && !dir.busy)
    #expect(dir.snapshot?.binding == "embedded:net1:2:self")
    #expect(await vault.secret == nil)
    let values = try #require(store.persistentDomain(forName: suite))
    #expect(values.count == 1 && !String(describing: values).contains(link))
    dir.suspend()
    #expect(dir.snapshot == nil && dir.binding != nil)
    await dir.refresh()
    #expect(await node.stops == 1)
    #expect(dir.snapshot?.binding == "embedded:net1:2:self")
    let restored = TailnetDirectory(store: store, secrets: vault, node: node)
    await restored.refresh()
    let snapshot = try #require(restored.snapshot)
    #expect(snapshot.isEmbedded && !snapshot.isLocal && snapshot.devices.count == 4)
    let before = await node.reads
    let routes = try await restored.savedRoutes(for: ["100.65.0.2", "fd7a:115c:a1e0::5", "192.168.1.1", "100.65.0.3"])
    #expect(await node.reads == before + 1)
    let route = try #require(routes["100.65.0.2"])
    #expect(await !restored.ownsRoute(route))
    await node.change(ownStatus)
    #expect(await restored.ownsRoute(route))
    await node.change(localStatus)
    #expect(await !restored.ownsRoute(route))
    #expect(routes.count == 2 && routes["fd7a:115c:a1e0::5"]?.peer == route.peer)
    let tunnel = try await restored.relay(for: route)
    #expect(tunnel.port == 12001 && tunnel.ticket.count == 32)
    await node.change(Data(String(decoding: localStatus, as: UTF8.self)
        .replacingOccurrences(of: "self", with: "other").utf8))
    await #expect(throws: Problem.cancelled) { _ = try await restored.savedRoutes(for: ["100.65.0.2"]) }
    await restored.refresh()
    #expect(restored.error == .changed && restored.snapshot == nil)
    await node.blockDelete(true)
    await restored.unlink()
    #expect(restored.error == .keychain && restored.binding != nil)
    await node.blockDelete(false)
    await restored.unlink()
    #expect(await node.forgotten)
    #expect(restored.binding == nil && restored.snapshot == nil)
    await #expect(throws: Problem.noRoute) { _ = try await restored.relay(for: route) }
}

@MainActor @Test func tailnetPendingAndCancelledSignInNeverPublishPeers() async throws {
    let suite = "dev.terrytan.Fommi.pending." + UUID().uuidString
    let store = try #require(UserDefaults(suiteName: suite))
    defer { store.removePersistentDomain(forName: suite) }
    let node = TestNode([Data(#"{"BackendState":"NeedsMachineAuth"}"#.utf8)])
    let dir = TailnetDirectory(store: store, node: node)
    await dir.signIn { _ in Issue.record("Unexpected browser") }
    #expect(dir.error == .awaitingApproval && dir.binding == nil && dir.snapshot == nil)
    await node.change(try loginStatus("https://login.tailscale.com/a/test"))
    await Task {
        await dir.signIn { _ in withUnsafeCurrentTask { $0?.cancel() } }
    }.value
    #expect(dir.binding == nil && dir.snapshot == nil && !dir.busy && !dir.signingIn)
    #expect(await node.stops == 2)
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
