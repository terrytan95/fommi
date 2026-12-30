import Foundation
import Network

@MainActor
final class Listener {
    private let listener: NWListener
    private(set) var port: UInt16?
    private(set) var stopped = false

    init(device: DeviceIdentity, loopbackOnly: Bool = false, port: UInt16? = nil) throws {
        let parameters = try FommiTLS.parameters(device)
        if loopbackOnly {
            parameters.requiredInterfaceType = .loopback
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port ?? 0)!)
        }
        listener = try NWListener(using: parameters, on: loopbackOnly ? .any : NWEndpoint.Port(rawValue: port ?? Packet.port)!)
    }

    func start(status: @escaping @MainActor (Problem?) -> Void,
               accept: @escaping @MainActor (NWConnection) -> Void) {
        listener.stateUpdateHandler = { [weak self] state in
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

    func stop() {
        stopped = true
        port = nil
        listener.cancel()
    }
}
