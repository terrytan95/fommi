import Foundation
import Network
import Observation

struct CableOffer: Codable, Equatable {
    static let port: UInt16 = 49273
    let name: String
    let addresses: [String]

    var valid: Bool {
        guard name.utf8.count <= 96, (1...4).contains(addresses.count),
              Computer(name: name, addresses: addresses, kind: .desktop).valid else { return false }
        // An offline Mac can still supply its Bonjour name for use after unplugging.
        return addresses.allSatisfy {
            PairingCode.local($0) || ($0.hasSuffix(".local") && $0.filter { $0 == "." }.count == 1)
        }
    }
}

// A local app can also dial loopback. Require the user to match the Mac's live TLS fingerprint.
@MainActor @Observable
final class CableReceiver {
    private(set) var pending: (offer: CableOffer, peer: Fingerprint)?
    private(set) var issue: Problem?
    private var listener: Listener?
    private var link: Link?
    private var expiry: Task<Void, Never>?
    private var request: UUID?
    var port: UInt16? { listener?.port }

    func start(_ model: Workspace, port: UInt16 = CableOffer.port) async {
        guard !model.accessLocked, !model.demo, !model.storageError, !model.pairingByCode, model.session.target == nil,
              request == nil else { issue = .busy; return }
        let id = UUID()
        request = id
        issue = nil
        do {
            let device = try await model.pairingStore.identity()
            guard id == request, !model.accessLocked, !Task.isCancelled else { return }
            let local = try device.credentials().fingerprint
            let server = try Listener(device: device, loopbackOnly: true, port: port)
            listener = server
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(PairingCode.lifetime)) } catch { return }
                self?.stop(.timeout)
            }
            server.start { [weak self] error in
                if let error { self?.stop(error) }
            } accept: { [weak self] connection in
                guard let self, self.request == id, !model.accessLocked, link == nil else { connection.cancel(); return }
                self.listener?.stop()
                receive(Link(connection), local: local, model: model)
            }
        } catch {
            if request == id { stop(error as? Problem ?? .cannotListen) }
        }
    }

    private func receive(_ channel: Link, local: Fingerprint, model: Workspace) {
        link = channel
        Task {
            do {
                let peer = try await channel.start()
                guard peer != local, channel.selectedAddress == "127.0.0.1" else { throw Problem.identity }
                let packet = try await channel.read()
                guard link === channel, packet.type == .cableOffer, let offer = packet.cable,
                      offer.valid else { throw Problem.incompatible }
                channel.arm(for: .seconds(90))
                pending = (offer, peer)
                let reply = try await channel.read()
                guard link === channel, pending == nil, reply.type == .paired else { throw Problem.refused }
                let known = try await model.pairingStore.pins()
                guard link === channel, !model.pairingByCode else { throw Problem.cancelled }
                let id = known.first { $0.value == peer }?.key ?? UUID()
                model.pairingByCode = true
                defer { model.pairingByCode = false }
                try await model.saveVerified(peer, id: id, name: offer.name, kind: .desktop,
                                             addresses: offer.addresses)
                stop()
            } catch {
                if link === channel { stop(error as? Problem ?? .lost) }
            }
        }
    }

    func confirm() {
        guard let link, link.closed == nil, let pending else { return }
        self.pending = nil
        link.arm(for: .seconds(5))
        link.send(Packet(type: .pair, ticket: pending.peer.bytes))
    }

    func stop(_ problem: Problem? = nil) {
        request = nil
        pending = nil
        issue = problem
        listener?.stop()
        listener = nil
        link?.close()
        link = nil
        expiry?.cancel()
        expiry = nil
    }
}
