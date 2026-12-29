import Foundation
import Testing
@testable import Fommi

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
    var settings = PictureState(target: Picture(), capabilities: .demo)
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
