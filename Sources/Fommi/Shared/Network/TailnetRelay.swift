import Foundation
import Network
import Security

struct TailnetRelay: Sendable {
    let port: UInt16
    let ticket: Data

    @MainActor func open(_ device: DeviceIdentity) throws -> Link {
        guard ticket.count == 32, port != 0, let endpoint = NWEndpoint.Port(rawValue: port) else {
            throw Problem.noRoute
        }
        let parameters = try FommiTLS.parameters(device)
        parameters.requiredInterfaceType = .loopback
        parameters.preferNoProxies = true
        let preface = NWProtocolFramer.Options(definition: RelayPreface.definition)
        preface["ticket"] = ticket
        // Place the local one-use ticket below TLS. It never reaches the peer.
        parameters.defaultProtocolStack.applicationProtocols.append(preface)
        let link = Link(NWConnection(host: "127.0.0.1", port: endpoint, using: parameters))
        link.embedded = true
        return link
    }
}

private final class RelayPreface: NWProtocolFramerImplementation {
    static let label = "Fommi local relay"
    static let definition = NWProtocolFramer.Definition(implementation: RelayPreface.self)
    init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        guard let ticket = framer.options["ticket"] as? Data, ticket.count == 32 else {
            framer.markFailed(error: .posix(.EINVAL))
            return .willMarkReady
        }
        framer.writeOutput(data: ticket)
        framer.passThroughInput()
        framer.passThroughOutput()
        return .ready
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int { 0 }
    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
                      messageLength: Int, isComplete: Bool) {
        do { try framer.writeOutputNoCopy(length: messageLength) }
        catch { framer.markFailed(error: .posix(.EIO)) }
    }
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}
