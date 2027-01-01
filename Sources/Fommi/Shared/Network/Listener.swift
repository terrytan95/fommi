import Foundation
import Network

@MainActor
final class Listener {
    private let listener: NWListener
    private var termination: Task<Void, Never>?
    private(set) var port: UInt16?
    private(set) var stopped = false

    init(device: DeviceIdentity, loopbackOnly: Bool = false, port: UInt16? = nil, localAddress: String? = nil) throws {
        let parameters = try FommiTLS.parameters(device)
        if loopbackOnly {
            parameters.requiredInterfaceType = .loopback
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port ?? 0)!)
        } else if let localAddress {
            guard let ip = TailnetDevice.address(localAddress) else { throw Problem.cannotListen }
            parameters.requiredLocalEndpoint = .hostPort(host: .init(ip), port: NWEndpoint.Port(rawValue: port ?? Packet.port)!)
        }
        listener = try NWListener(using: parameters, on: loopbackOnly || localAddress != nil ? .any : NWEndpoint.Port(rawValue: port ?? Packet.port)!)
    }

    func start(status: @escaping @MainActor (Problem?) -> Void,
               accept: @escaping @MainActor (NWConnection) -> Void) {
        guard !stopped, termination == nil else { return }
        let cancelled = AsyncStream<Void>.makeStream()
        termination = Task { [stream = cancelled.stream] in for await _ in stream {} }
        listener.stateUpdateHandler = { [weak self, signal = cancelled.continuation] state in
            switch state {
            case .cancelled, .failed: signal.finish()
            default: break
            }
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                switch state {
                case .ready:
                    self.port = self.listener.port?.rawValue
                    status(nil)
                case .failed, .waiting:
                    self.stop()
                    status(.cannotListen)
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, !self.stopped, self.port != nil else { connection.cancel(); return }
                accept(connection)
            }
        }
        listener.start(queue: FommiTLS.io)
    }

    func advertiseCode(as name: String?) {
        guard !stopped else { return }
        listener.service = name.map { NWListener.Service(name: $0, type: PairDigits.service) }
    }

    func waitForStop() async {
        await termination?.value
    }

    func stop() {
        stopped = true
        port = nil
        listener.cancel()
    }
}
