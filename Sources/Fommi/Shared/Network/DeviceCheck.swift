import Foundation

extension Workspace {
    func canCheck(_ computer: Computer) -> Bool {
        !accessLocked && !demo && !storageError && library.roles.controller && !pairingByCode && session.target == nil &&
            computer.bridge?.automatic != false && !paths.values.contains(.probing)
    }

    // Check only the selected saved address. Never open a relay or send a session request.
    func checkDevice(_ id: UUID, address: String,
                     open: @escaping (String, DeviceIdentity) throws -> Link = {
                         try Link(address: $0, device: $1)
                     }) {
        guard let computer = library.computer(id), computer.valid, computer.addresses.contains(address),
              canCheck(computer) else { return }
        paths[id] = .probing
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let saved = try await pairingStore.pins()
                try Task.checkCancellation()
                let expected = saved[id]
                let reply = try await HostAvailability.probe(address, expected: expected, open: open)
                try Task.checkCancellation()
                guard !saved.contains(where: { $0.key != id && $0.value == reply.peer }) else {
                    throw Problem.duplicatePeer
                }
                recordPath(.replied(verified: expected != nil), for: id, address: address, expires: reply.expires)
            } catch Problem.cancelled {
                if !Task.isCancelled { paths[id] = nil }
            } catch {
                guard !Task.isCancelled else { return }
                recordPath(.failed(error as? Problem ?? .secureStore), for: id, address: address)
            }
        }
        probe = (id, task)
    }

    func recordPath(_ outcome: PathStatus.Outcome, for id: UUID, address: String? = nil,
                    expires: ContinuousClock.Instant = .now + HostAvailability.lifetime) {
        let result = PathStatus.recent(outcome, address: address, expires: expires)
        paths[id] = result
        Task { [weak self] in
            try? await Task.sleep(until: expires, clock: .continuous)
            if self?.paths[id] == result { self?.paths[id] = nil }
        }
    }

    func recentPath(_ id: UUID, at now: ContinuousClock.Instant = .now) -> (outcome: PathStatus.Outcome, address: String?)? {
        guard case let .recent(outcome, address, expires) = paths[id], now < expires else { return nil }
        return (outcome, address)
    }
}
