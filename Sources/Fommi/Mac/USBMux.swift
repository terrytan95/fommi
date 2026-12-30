import Foundation
import Network

// Only the system's USB transport to Fommi's loopback port. No Wi-Fi devices or OS pairing records.
final class USBMux: NWProtocolFramerImplementation {
    static let label = "Fommi USB"
    private var tag: UInt32 = 1
    private var payloadSize: Int?

    @MainActor static func open(_ identity: DeviceIdentity) throws -> Link {
        Link(NWConnection(to: .unix(path: "/var/run/usbmuxd"), using: try parameters(identity)))
    }

    static func parameters(_ identity: DeviceIdentity) throws -> NWParameters {
        let parameters = try FommiTLS.parameters(identity)
        let definition = NWProtocolFramer.Definition(implementation: USBMux.self)
        // Negotiate the cable first. TLS must start above this framer, including on a Unix socket.
        parameters.defaultProtocolStack.applicationProtocols.append(NWProtocolFramer.Options(definition: definition))
        return parameters
    }

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        send(["MessageType": "ListDevices"], via: framer)
        return .willMarkReady
    }

    private func send(_ message: [String: Any], via framer: NWProtocolFramer.Instance) {
        let request = message.merging(["ProgName": "Fommi", "ClientVersionString": "Fommi",
                                       "kLibUSBMuxVersion": 3]) { first, _ in first }
        guard let body = try? PropertyListSerialization.data(fromPropertyList: request, format: .xml, options: 0)
        else { framer.markFailed(error: .posix(.EINVAL)); return }
        let header: [UInt32] = [UInt32(16 + body.count), 1, 8, tag]
        framer.writeOutput(data: header.map(\.littleEndian).withUnsafeBytes { Data($0) } + body)
    }

    private struct Devices: Decodable {
        struct Device: Decodable {
            struct Properties: Decodable {
                let ConnectionType: String
                let DeviceID: UInt32?
            }
            let DeviceID: UInt32?
            let Properties: Properties
        }
        let DeviceList: [Device]
    }

    private struct Reply: Decodable { let MessageType: String; let Number: Int }

    static func singleUSB(_ data: Data) throws -> UInt32 {
        let list = try PropertyListDecoder().decode(Devices.self, from: data)
        let devices = list.DeviceList.filter { $0.Properties.ConnectionType == "USB" }
        guard devices.count == 1, let only = devices.first, let id = only.DeviceID,
              id > 0, id == only.Properties.DeviceID else { throw Problem.unreachable }
        return id
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while true {
            let count = payloadSize ?? 16
            var bytes: Data?
            _ = framer.parseInput(minimumIncompleteLength: count, maximumLength: count) { buffer, _ in
                guard let buffer, buffer.count == count else { return 0 }
                bytes = Data(buffer)
                return count
            }
            guard let bytes else { return count }
            if payloadSize == nil {
                let header = bytes.withUnsafeBytes { raw in
                    [0, 4, 8, 12].map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)) }
                }
                guard (17...65536).contains(header[0]), header[1...] == [1, 8, tag] else { break }
                payloadSize = Int(header[0]) - 16
                continue
            }
            if tag == 1 {
                guard let id = try? Self.singleUSB(bytes) else { break }
                tag = 2
                payloadSize = nil
                send(["MessageType": "Connect", "DeviceID": id, "PortNumber": CableOffer.port.bigEndian], via: framer)
                return 16
            }
            guard let reply = try? PropertyListDecoder().decode(Reply.self, from: bytes),
                  reply.MessageType == "Result", reply.Number == 0 else { break }
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
            return 0
        }
        framer.markFailed(error: .posix(.ENODEV))
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
                      messageLength: Int, isComplete: Bool) {
        framer.markFailed(error: .posix(.EPROTO))
    }

    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
