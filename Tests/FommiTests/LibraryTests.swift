import Foundation
import Testing
@testable import Fommi

@Test func suggestedComputerNames() {
    #expect(Computer.suggestedName(for: "studio-mac.local") == "Studio Mac")
    #expect(Computer.suggestedName(for: "Gaming-PC,100.64.0.1") == "Gaming PC")
    #expect(Computer.suggestedName(for: "100.64.0.1") == "100.64.0.1")
    #expect(Computer.suggestedName(for: "fd00::1") == "fd00::1")
    #expect(Computer.suggestedName(for: "https://example.com") == "")
}

@Test func candidateValidation() {
    #expect(Computer.endpoints("office.local, 100.64.1.2, OFFICE.local, ::1") == ["office.local", "100.64.1.2", "::1"])
    for invalid in ["", "a,,b", "https://example.org", "user@host", " ", "10.0.0.333", "-host", "host:443", "a..b"] {
        #expect(Computer.endpoints(invalid) == nil)
    }
}

@Test func rolesAndIndependentInboundControl() {
    #expect(Roles().permissions.isEmpty)
    #expect(Roles(controller: true, host: true).permissions == [.screen, .input])
    var host = Host(accepting: true, guests: [.init(name: "Tablet", canControl: true)])
    host.accepting = false
    #expect(host.guests.count == 1)
    host.stop(host.guests[0].id)
    #expect(host.guests.isEmpty)
    host.permissions = [.screen: .available, .input: .limited]
    #expect(host.missing == [.input])
    host.permissions[.screen] = .unknown
    #expect(host.missing == [.screen, .input])
}

@Test func independentChoicesAndRollback() throws {
    let limited = PictureCapabilities(pairs: [.init(resolution: .fullHD, rate: .sixty),
                                                  .init(resolution: .hd, rate: .thirty),
                                                  .init(resolution: .hd, rate: .sixty)])
    var settings = PictureState(target: Picture(), capabilities: limited)
    let first = Picture(resolution: .fullHD, rate: .sixty)
    let tokenID = settings.request(first)
    let token = try #require(tokenID)
    #expect(settings.applied == nil)
    settings.resolve(token, applied: first)
    #expect(settings.measuredFPS == nil)
    #expect(settings.request(Picture(resolution: .qhd, rate: .sixty)) == nil)
    #expect(settings.requested == first && settings.applied == first && settings.status == .unsupported)
    let secondID = settings.request(Picture(resolution: .hd, rate: .thirty))
    let second = try #require(secondID)
    let lastID = settings.request(Picture(resolution: .hd, rate: .sixty))
    let last = try #require(lastID)
    settings.resolve(second, applied: Picture(resolution: .hd, rate: .thirty))
    #expect(settings.status == .applying)
    settings.resolve(last, applied: Picture(resolution: .hd, rate: .thirty))
    #expect(settings.requested == first && settings.applied == first && settings.status == .failed)
    #expect(!PictureCapabilities.unknown.supports(first))
}

@MainActor @Test func fifteenFPSRemainsReadableByThePreviousLibraryWithoutChangingTheWire() throws {
    struct PreviousLibrary: Decodable {
        struct PriorPicture: Decodable {
            enum Rate: Int, Decodable { case auto = 0, thirty = 30, sixty = 60 }
            let rate: Rate
        }
        struct Entry: Decodable { let picture: PriorPicture? }
        let defaults: PriorPicture
        let computers: [Entry]
    }
    let suite = "dev.terrytan.Fommi.compat." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: storage)
    var computer = Computer(name: "Older library", addresses: ["test.invalid"], kind: .mini)
    let desired = Picture(resolution: .hd, rate: .fifteen)
    computer.picture = desired
    model.saveComputer(computer)
    model.library.defaults.rate = .fifteen
    let saved = try #require(storage.data(forKey: Workspace.storageKey))
    let previous = try JSONDecoder().decode(PreviousLibrary.self, from: saved)
    #expect(previous.defaults.rate == .auto && previous.computers.first?.picture?.rate == .auto)
    let restored = Workspace(storage: storage)
    #expect(restored.library.defaults.rate == .fifteen && restored.library.computers.first?.picture == desired)
    let wire = try JSONEncoder().encode(desired)
    let fields = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
    #expect(fields.count == 2 && fields["rate"] as? Int == 15)
}

@Test func legacyAutoPullRemainsInsideTheOriginalOffer() throws {
    let offer = try #require(Packet.offer(.jpeg).choices)
    for size in [Picture.Resolution.auto, .hd, .fullHD, .qhd] {
        let request = Picture(resolution: size)
        let reply = try #require(PictureCapabilities.jpeg.select(request))
        #expect(offer.contains(reply))
        #expect(reply == PictureCapabilities.legacy.select(request))
    }
}

@Test func autoRatePrefersSixtyWithoutBreakingOlderHostsOrUserChoices() throws {
    let defaults = Library().defaults
    let current = PictureCapabilities.jpeg
    let legacy = PictureCapabilities.legacy
    #expect(current.select(current.controllerRequest(defaults)) == Picture(resolution: .fullHD, rate: .sixty))
    #expect(legacy.select(legacy.controllerRequest(defaults)) == Picture(resolution: .fullHD, rate: .thirty))
    for size in Picture.Resolution.allCases {
        let target = Picture(resolution: size)
        #expect(current.controllerRequest(target) == Picture(resolution: size, rate: .sixty))
        #expect(legacy.controllerRequest(target) == target)
    }
    for rate in [Picture.Rate.fifteen, .thirty, .sixty, .oneTwenty, .oneSixtyFive] {
        #expect(current.controllerRequest(Picture(rate: rate)) == Picture(rate: rate))
    }
}

@Test func pictureShortcutsInclude480pWithoutChangingLegacyOffers() throws {
    let sd = try #require(Picture.Resolution(rawValue: "854x480"))
    #expect(sd.box == CGSize(width: 854, height: 480))
    let target = Picture(resolution: sd, rate: .sixty)
    #expect(Packet.offer(.jpeg).pictureOffer?.supports(target) == true)
    let old = Packet(type: .offer, choices: PictureCapabilities.basicModes, profile: "jpeg-2")
    #expect(old.pictureOffer?.supports(target) == false)
    #expect(old.pictureOffer?.supports(Picture(resolution: .fullHD, rate: .sixty)) == true)
}

@Test func extendedPictureOptionsStayIndependentAndCompatible() throws {
    let sizes = Picture.Resolution.allCases.filter { $0 != .auto }
    let rates = Picture.Rate.allCases.filter { $0 != .auto }
    #expect(Set(sizes.map(\.title)).count >= 20)
    #expect(Set([120, 144, 165]).isSubset(of: rates.map(\.rawValue)))
    #expect(PictureCapabilities.jpeg.pairs.count == sizes.count * rates.count)
    let offer = try Packet.offer(.jpeg).encode()
    #expect(offer.count < 512)
    let parsed = try Packet.parse(Data(offer.dropFirst(4)))
    #expect(parsed.pictureOffer == .jpeg)
    #expect(Packet(type: .offer, choices: parsed.choices).pictureOffer == .legacy)
    #expect(Packet(type: .offer, choices: [Picture()], profile: "jpeg-2").pictureOffer == nil)
    #expect(PictureCapabilities.legacy.select(Picture(rate: .oneTwenty)) == nil)
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    encoder.userInfo[Picture.libraryFormat] = true
    decoder.userInfo[Picture.libraryFormat] = true
    for size in sizes {
        #expect(size.box.width > 0 && size.box.height > 0 && size.box.width <= 3840 && size.box.height <= 2160)
        for rate in rates {
            let p = Picture(resolution: size, rate: rate)
            #expect(PictureCapabilities.jpeg.select(p) == p)
            let saved = try encoder.encode(p)
            let old = try JSONDecoder().decode(Picture.self, from: saved)
            #expect([.auto, .hd, .fullHD, .qhd].contains(old.resolution))
            #expect([.auto, .thirty, .sixty].contains(old.rate))
            #expect(try decoder.decode(Picture.self, from: saved) == p)
            #expect(try JSONDecoder().decode(Picture.self, from: JSONEncoder().encode(p)) == p)
        }
    }
}

@MainActor @Test func deleteDevicePersistsAndClearsOnlyItsLocalData() async throws {
    let suite = "Fommi.delete." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let model = Workspace(storage: defaults, snapshotFolder: folder)
    let vault = try TemporaryVault()
    model.pairingStore = vault
    let pin = try DeviceIdentity().credentials().fingerprint
    let otherPin = try DeviceIdentity().credentials().fingerprint
    var hub = Computer(name: "Studio", addresses: ["studio.local"], kind: .mini)
    hub.lastUsed = .now
    var other = Computer(name: "Studio", addresses: ["desk.local"], kind: .desktop)
    other.bridge = BridgeRoute(computer: hub.id, bridgePin: pin, destination: otherPin, automatic: true)
    for (record, peer) in [(hub, pin), (other, otherPin)] {
        model.saveComputer(record)
        model.library.toggleFavorite(record.id)
        try await vault.remember(peer, for: record.id)
    }
    await model.refreshPins()
    model.relayTargets[hub.id] = pin
    model.paths[hub.id] = .unreachable
    model.selection = hub.id
    model.snapshots.setEnabled(true)
    let key = SessionSnapshots.Key(device: hub.id, peer: pin.bytes, connected: try #require(hub.lastUsed))
    let frame = try #require(DemoDesktop.render(for: hub, resolution: .hd))
    model.snapshots.save(DisplayFrame(frame), for: key)
    try await waitFor { model.snapshots.revisions[hub.id] != nil }
    let stream = try #require(model.session.begin(other.id, preferences: Picture()))
    #expect(!model.canDeleteDevice(hub))
    model.session.finish(stream, reason: .cancelled)
    model.relayActivity = other.displayName
    #expect(!model.canDeleteDevice(hub))
    model.relayActivity = nil
    try await model.deleteDevice(hub)
    #expect(model.selection == nil && model.paths[hub.id] == nil && model.relayTargets[hub.id] == nil)
    #expect(model.pins == [other.id: otherPin])
    #expect(await vault.pins() == model.pins)
    #expect(await model.snapshots.load(key) == nil)
    let restored = Workspace(storage: defaults, snapshotFolder: folder)
    other.bridge = nil
    #expect(restored.library.valid && restored.library.computers == [other])
    #expect(restored.library.pinned == [other] && restored.library.recent.isEmpty)
}

@MainActor @Test func deleteDeviceRejectsActiveStaleAndMissingRecords() async throws {
    let model = Workspace(demoAt: .now)
    let hub = model.library.pinned[0]
    let target = model.library.pinned[1]
    model.connect(target.id)
    await #expect(throws: Problem.busy) { try await model.deleteDevice(target) }
    #expect(model.session.target == target.id)
    model.disconnect()
    model.library.update(hub.id) { $0.nickname = "Renamed" }
    await #expect(throws: Problem.busy) { try await model.deleteDevice(hub) }
    await #expect(throws: Problem.busy) { try await model.deleteDevice(target) }
    let current = try #require(model.library.computer(target.id))
    try await model.deleteDevice(current)
    await #expect(throws: Problem.busy) { try await model.deleteDevice(current) }
    #expect(model.library.computer(hub.id)?.nickname == "Renamed")
}

private actor LockedPairings: PairingStore {
    func storedIdentity() throws -> DeviceIdentity? { throw Problem.secureStore }
    func identity() throws -> DeviceIdentity { throw Problem.secureStore }
    func pins() throws -> [UUID: Fingerprint] { throw Problem.secureStore }
    func remember(_ peer: Fingerprint, for device: UUID) throws { throw Problem.secureStore }
    func forget(_ device: UUID) throws { throw Problem.secureStore }
}

@MainActor @Test func deleteDeviceKeepsTheRecordOnKeychainFailure() async throws {
    let suite = "Fommi.delete." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = Workspace(storage: defaults)
    model.pairingStore = LockedPairings()
    let record = Computer(name: "Studio", addresses: ["studio.local"], kind: .desktop)
    model.saveComputer(record)
    model.library.toggleFavorite(record.id)
    let pin = try DeviceIdentity().credentials().fingerprint
    model.pins[record.id] = pin
    let before = model.library
    await #expect(throws: Problem.secureStore) { try await model.deleteDevice(record) }
    #expect(model.library == before && Workspace(storage: defaults).library == before)
    #expect(model.pins[record.id] == pin && model.canDeleteDevice(record))
}
