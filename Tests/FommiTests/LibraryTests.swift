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
