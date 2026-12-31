import Foundation
import Network

extension Problem {
    var permitsRelayFallback: Bool {
        switch self {
        case .unreachable, .portClosed, .noRoute, .nameResolution, .timeout: true
        default: false
        }
    }
}

// Controller preferences contain both pins. Replacing either identity invalidates the route.
struct BridgeRoute: Codable, Equatable, Sendable {
    let computer: UUID
    let bridgePin: Fingerprint
    let destination: Fingerprint
    let automatic: Bool
}

// Carries one inner Fommi TLS connection, never a destination supplied by the network.
// The two outer TLS links have already authenticated both hops before forwarding starts.
@MainActor
final class SessionCircuit {
    private let outer: Link
    private var other: Link?
    private var inner: Link?
    private var adapter: NWConnection?
    private var listener: NWListener?
    private var finishWaiting: (() -> Void)?
    private var stopped = false

    init(_ outer: Link) {
        self.outer = outer
        outer.circuit = self
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        finishWaiting?()
        finishWaiting = nil
        listener?.cancel()
        adapter?.cancel()
        other?.close(.lost)
        outer.close(.lost)
        inner?.close(.lost)
        inner = nil
    }

    func join(_ destination: Link) {
        other = destination
        destination.circuit = self
        forward(destination.connection)
    }

    private func forward(_ socket: NWConnection) {
        renew()
        pump(outer.connection, socket)
        pump(socket, outer.connection)
    }

    private func renew() {
        // Allow time for the final host's approval dialog. Inner media deadlines still apply.
        outer.arm(for: .seconds(85), problem: .lost)
        other?.arm(for: .seconds(85), problem: .lost)
    }

    // One bounded write per direction. Slow readers apply backpressure to the sender.
    private func pump(_ source: NWConnection, _ destination: NWConnection) {
        guard !stopped else { return }
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] bytes, _, _, _ in
            guard let bytes, !bytes.isEmpty else {
                Task { @MainActor in self?.stop() }
                return
            }
            destination.send(content: bytes, completion: .contentProcessed { error in
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    guard error == nil else { self.stop(); return }
                    self.renew()
                    self.pump(source, destination)
                }
            })
        }
    }

    // Network.framework needs a TCP endpoint for its TLS stack. Use a single-use local
    // adapter at each end. The bridge itself has neither endpoint's private key.
    private enum Event: Sendable { case listening(NWEndpoint.Port), accepted(NWConnection) }

    func open(device: DeviceIdentity, server: Bool) async throws -> (Link, Fingerprint) {
        do {
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await establish(device, server: server)
            } onCancel: { Task { @MainActor in self.stop() } }
        } catch {
            stop()
            throw error
        }
    }

    private func establish(_ device: DeviceIdentity, server: Bool) async throws -> (Link, Fingerprint) {
        guard !stopped, outer.closed == nil else { throw Problem.lost }
        let parameters = try server ? FommiTLS.parameters(device) : NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let local = try NWListener(using: parameters)
        listener = local
        let (events, sink) = AsyncThrowingStream.makeStream(of: Event.self)
        finishWaiting = { sink.finish(throwing: Problem.lost) }
        defer { local.cancel(); finishWaiting = nil; sink.finish() }
        local.newConnectionLimit = 1
        local.newConnectionHandler = { connection in sink.yield(.accepted(connection)) }
        local.stateUpdateHandler = { [weak local] state in
            switch state {
            case .ready:
                if let port = local?.port { sink.yield(.listening(port)) }
                else { sink.finish(throwing: Problem.cannotListen) }
            case .failed, .waiting: sink.finish(throwing: Problem.cannotListen)
            default: break
            }
        }
        local.start(queue: FommiTLS.io)
        var handshake: Task<Fingerprint, Error>?
        var client: Link?
        var ticket = Data()
        for try await event in events {
            guard !stopped else { throw Problem.lost }
            switch event {
            case .listening(let port):
                if server {
                    let tcp = NWParameters.tcp
                    tcp.requiredInterfaceType = .loopback
                    tcp.preferNoProxies = true
                    let socket = NWConnection(host: "127.0.0.1", port: port, using: tcp)
                    adapter = socket
                    socket.start(queue: FommiTLS.io)
                    forward(socket)
                } else {
                    var random = SystemRandomNumberGenerator()
                    ticket = Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &random) })
                    let link = try TailnetRelay(port: port.rawValue, ticket: ticket).open(device)
                    link.embedded = outer.embedded
                    link.circuit = self
                    inner = link
                    client = link
                    handshake = Task { try await link.start() }
                }
            case .accepted(let incoming):
                local.cancel()
                if server {
                    let link = Link(incoming)
                    link.circuit = self
                    inner = link
                    return (link, try await link.start())
                }
                adapter = incoming
                incoming.start(queue: FommiTLS.io)
                guard let client, let handshake else { throw Problem.incompatible }
                let valid = await withCheckedContinuation { continuation in
                    let token = ticket
                    incoming.receive(minimumIncompleteLength: token.count, maximumLength: token.count) { data, _, _, _ in
                        continuation.resume(returning: data == token)
                    }
                }
                guard valid, !stopped else { throw Problem.identity }
                forward(incoming)
                return (client, try await handshake.value)
            }
        }
        throw Problem.lost
    }
}

extension Computer {
    var directCandidates: [String] {
        let local = addresses.filter { TailnetDevice.address($0) == nil }
        return local + addresses.filter { TailnetDevice.address($0) != nil }
    }

    var relayLANAddress: String? {
        addresses.first { literal in
            guard let address = IPv4Address(literal) else { return false }
            let ip = address.rawValue
            return ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1]))
                || (ip[0] == 192 && ip[1] == 168)
        }
    }
}
