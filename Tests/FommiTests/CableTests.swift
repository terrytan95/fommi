import Foundation
import Network
import Testing
@testable import Fommi

private func usbDevice(_ id: Int, _ type: String) -> [String: Any] {
    ["DeviceID": id, "Properties": ["ConnectionType": type, "DeviceID": id] as [String: Any]]
}

private func plist(_ values: [String: Any]) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
}

@MainActor @Test func cableEligibilityAndTargets() throws {
    #expect(PairingInvite.automaticUSB(paired: false, uptime: nil))
    for paired in [nil, true] as [Bool?] {
        #expect(PairingInvite.automaticUSB(paired: paired, uptime: 599.999))
        for seconds in [nil, -1, 600, 60_000] as [Double?] {
            #expect(!PairingInvite.automaticUSB(paired: paired, uptime: seconds))
        }
    }
    let wired = usbDevice(3, "USB")
    let wifi = usbDevice(4, "Network")
    #expect(try USBMux.singleUSB(plist(["DeviceList": [wired, wifi]])) == 3)
    let networkWithoutID: [String: Any] = ["Properties": ["ConnectionType": "Network"]]
    let usbWithoutID: [String: Any] = ["Properties": ["ConnectionType": "USB"]]
    #expect(try USBMux.singleUSB(plist(["DeviceList": [networkWithoutID, wired]])) == 3)
    for invalid in [[], [wifi], [wired, usbDevice(5, "USB")], [usbDevice(0, "USB")],
                    [usbWithoutID], [wired, usbWithoutID]] {
        #expect(throws: (any Error).self) { try USBMux.singleUSB(plist(["DeviceList": invalid])) }
    }
    #expect(CableOffer(name: "Studio", addresses: ["studio.local", "192.168.1.1"]).valid)
    for invalid in ["", ".local", "name.site.local", "8.8.8.8", "::1", "https://mac.local", "mac.local:80"] {
        #expect(!CableOffer(name: "Studio", addresses: [invalid]).valid)
    }
}

// A disposable USB multiplexer, not an OS pairing service. Forward only to the test listener.
@MainActor
private final class TestMux {
    let socket = FileManager.default.temporaryDirectory.appendingPathComponent("fm-" + UUID().uuidString.prefix(10))
    let listener: NWListener
    var ready = false
    var connected = false
    var connections: [NWConnection] = []

    init(port: UInt16) throws {
        let raw = NWParameters.tcp
        raw.requiredLocalEndpoint = .unix(path: socket.path)
        listener = try NWListener(using: raw)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .ready = state { self?.ready = true }
                if case .failed(let error) = state { Issue.record("Fixture failed \(error)") }
            }
        }
        listener.newConnectionHandler = { [weak self] socket in
            Task { @MainActor in
                guard let self else { socket.cancel(); return }
                do { try await self.accept(socket, port: port) }
                catch { socket.cancel(); Issue.record("Unexpected USB exchange \(error)") }
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener.cancel()
        for connection in connections { connection.cancel() }
        try? FileManager.default.removeItem(at: socket)
    }

    private func read(_ connection: NWConnection, _ count: Int) async throws -> Data {
        let data: Data? = await withCheckedContinuation { done in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
                done.resume(returning: data)
            }
        }
        guard let data, data.count == count else { throw Problem.lost }
        return data
    }

    private func accept(_ socket: NWConnection, port: UInt16) async throws {
        connections.append(socket)
        socket.start(queue: .main)
        for tag: UInt32 in [1, 2] {
            let header = try await read(socket, 16)
            let size = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            guard (17...65536).contains(size) else { throw Problem.incompatible }
            let body = try await read(socket, Int(size) - 16)
            let request = try #require(PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any])
            let reply: Data
            if tag == 1 {
                #expect(request["MessageType"] as? String == "ListDevices")
                reply = try plist(["DeviceList": [usbDevice(9, "Network"), usbDevice(10, "USB")]])
            } else {
                #expect(request["MessageType"] as? String == "Connect")
                #expect(request["DeviceID"] as? Int == 10)
                #expect(request["PortNumber"] as? Int == Int(CableOffer.port.bigEndian))
                reply = try plist(["MessageType": "Result", "Number": 0])
            }
            let prefix = [UInt32(16 + reply.count), 1, 8, tag].withUnsafeBytes { Data($0) }
            socket.send(content: prefix, completion: .idempotent)
            socket.send(content: reply, completion: .idempotent)
        }
        let mobile = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connections.append(mobile)
        mobile.start(queue: .main)
        connected = true
        Self.relay(socket, mobile)
        Self.relay(mobile, socket)
    }

    nonisolated private static func relay(_ source: NWConnection, _ target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 8192) { bytes, _, _, _ in
            guard let bytes, !bytes.isEmpty else { target.cancel(); return }
            target.send(content: bytes, completion: .contentProcessed { error in
                if error == nil { relay(source, target) }
            })
        }
    }
}

@MainActor @Test func cableNeedsMobileConfirmationAndLiveTLS() async throws {
    let suite = "dev.terrytan.Fommi.usb." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let host = Workspace(storage: storage), mobile = Workspace(storage: storage)
    host.pairingStore = try TemporaryVault()
    mobile.pairingStore = try TemporaryVault()
    let receiver = CableReceiver()
    defer { receiver.stop(); host.shutdown() }
    await receiver.start(mobile, port: 0)
    try await waitFor { receiver.port != nil || receiver.issue != nil }
    let mux = try TestMux(port: #require(receiver.port))
    defer { mux.stop() }
    try await waitFor { mux.ready }
    let task = Task {
        await host.invitation.startCable(model: host, confirmed: true, addresses: ["192.168.1.3"]) { identity in
            Link(NWConnection(to: .unix(path: mux.socket.path), using: try USBMux.parameters(identity)))
        }
    }
    defer { task.cancel() }
    try await waitFor { receiver.pending != nil || receiver.issue != nil || host.invitation.issue != nil }
    let pending = try #require(receiver.pending)
    #expect(mux.connected && pending.peer == host.invitation.cableFingerprint)
    #expect(mobile.library.computers.isEmpty && mobile.pins.isEmpty && !host.invitation.redeemed)
    receiver.confirm()
    try await waitFor { !mobile.pins.isEmpty || receiver.issue != nil }
    let saved = try #require(mobile.library.computers.first)
    #expect(saved.addresses.first == "192.168.1.3" && saved.lastUsed == nil)
    #expect(mobile.pins[saved.id] == pending.peer && mobile.paths[saved.id] == nil)
    #expect(!host.host.accepting && host.host.guests.isEmpty && mobile.session.target == nil)
    #expect(host.invitation.redeemed && host.library.pairedMobile == true)
}

@MainActor @Test func closingOrUnpluggingACableCannotSaveThePeer() async throws {
    let suite = "dev.terrytan.Fommi.cancel-cable." + UUID().uuidString
    let storage = try #require(UserDefaults(suiteName: suite))
    defer { storage.removePersistentDomain(forName: suite) }
    let mobile = Workspace(storage: storage)
    mobile.pairingStore = try TemporaryVault()
    let receiver = CableReceiver()
    defer { receiver.stop() }
    await receiver.start(Workspace(demoAt: .now), port: 0)
    #expect(receiver.issue == .busy && receiver.port == nil)
    for reason in ["cancel", "unplug", "earlyReply", "session"] {
        await receiver.start(mobile, port: 0)
        try await waitFor { receiver.port != nil || receiver.issue != nil }
        let sender = try Link(address: "127.0.0.1", port: #require(receiver.port), device: DeviceIdentity())
        defer { sender.close() }
        _ = try await sender.start()
        if reason == "session" {
            sender.send(Packet(type: .hello))
        } else {
            sender.send(Packet(type: .cableOffer, cable: CableOffer(name: "Test", addresses: ["test.local"])))
            try await waitFor { receiver.pending != nil }
            switch reason {
            case "cancel": receiver.stop()
            case "earlyReply": sender.send(Packet(type: .paired))
            default: sender.close()
            }
        }
        try await waitFor { receiver.pending == nil && (reason == "cancel" || receiver.issue != nil) }
        receiver.confirm()
        #expect(receiver.port == nil && mobile.pins.isEmpty && mobile.library.computers.isEmpty)
        #expect(mobile.session.target == nil && !mobile.pairingByCode)
    }
}

@MainActor @Test func oldLibraryDoesNotQualifyAsANewMac() throws {
    let data = try JSONEncoder().encode(Library())
    var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    old["pairedMobile"] = nil
    let decoded = try JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(decoded.valid && decoded.pairedMobile == nil)
    #expect(!PairingInvite.automaticUSB(paired: decoded.pairedMobile, uptime: 601))
    #expect(Library().pairedMobile == false)
}
