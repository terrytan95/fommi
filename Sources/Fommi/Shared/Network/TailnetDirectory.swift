import Foundation
import Observation

protocol TailnetSecrets: Actor {
    func tailnetCredential() throws -> TailnetCredential?
    func storeTailnet(_ credential: TailnetCredential?) throws
}

extension DeviceKeychain: TailnetSecrets {}

struct HostAvailability: Sendable {
    let peer: Fingerprint
    let control: Bool
    let expires: ContinuousClock.Instant

    // A one-use identity keeps a status check independent of enrollment and the controller's key.
    @MainActor static func check(_ address: String, expected: Fingerprint?,
                                 open: (String, DeviceIdentity) throws -> Link = {
                                     try Link(address: $0, device: $1)
                                 }) async throws -> Self {
        guard TailnetDevice.address(address) == address else { throw Problem.noRoute }
        try Task.checkCancellation()
        let channel = try open(address, DeviceIdentity())
        defer { channel.close() }
        return try await withTaskCancellationHandler {
            let peer = try await channel.start()
            if let expected, expected != peer { throw Problem.changedPeer }
            try Task.checkCancellation()
            channel.arm(for: .seconds(3))
            channel.send(Packet(type: .availability))
            let reply = try await channel.read()
            guard reply.type == .availabilityReply, let control = reply.control else { throw Problem.incompatible }
            return Self(peer: peer, control: control, expires: .now + .seconds(30))
        } onCancel: {
            Task { @MainActor in channel.close(.cancelled) }
        }
    }
}

@MainActor @Observable
final class TailnetDirectory {
    enum Outcome {
        case available(HostAvailability)
        case failed(Problem)
    }

    private static let key = "Fommi.tailnet.binding.v1"
    private let store: UserDefaults?
    private let secrets: any TailnetSecrets
    private let read: @Sendable (TailnetCredential?) async throws -> TailnetSnapshot
    @ObservationIgnored private var generation = 0
    private(set) var snapshot: TailnetSnapshot?
    private(set) var binding: String?
    private(set) var error: TailnetError?
    private(set) var busy = false
    private(set) var checking: String?
    private(set) var outcomes: [String: Outcome] = [:]

    init(store: UserDefaults?, secrets: any TailnetSecrets = DeviceKeychain.shared,
         read: @escaping @Sendable (TailnetCredential?) async throws -> TailnetSnapshot = { credential in
             if let credential { return try await TailnetAPI.directory(credential) }
             #if os(macOS)
             return try await TailnetClient.directory()
             #else
             throw TailnetError.client
             #endif
         }) {
        self.store = store
        self.secrets = secrets
        self.read = read
        binding = store?.string(forKey: Self.key)
    }

    func clear() {
        generation += 1
        snapshot = nil
        outcomes = [:]
        error = nil
    }

    func unlink() async {
        guard let store, !busy else { return }
        busy = true
        defer { busy = false }
        clear()
        if binding?.hasPrefix("oauth:") == true {
            do { try await secrets.storeTailnet(nil) }
            catch { self.error = .keychain; return }
        }
        store.removeObject(forKey: Self.key)
        binding = nil
        error = nil
    }

    func bind(_ credential: TailnetCredential? = nil) async {
        guard let store, binding == nil, !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        let page = generation
        do {
            let result = try await read(credential)
            guard generation == page else { return }
            try Task.checkCancellation()
            if let credential {
                guard result.binding == "oauth:\(credential.clientID)" else { throw TailnetError.changed }
                do { try await secrets.storeTailnet(credential) }
                catch { throw TailnetError.keychain }
            } else if !result.isLocal { throw TailnetError.changed }
            store.set(result.binding, forKey: Self.key)
            binding = result.binding
            if generation == page && !Task.isCancelled { snapshot = result }
        } catch { if generation == page { fail(error) } }
    }

    private func current() async throws -> TailnetSnapshot {
        guard let binding, store != nil else { throw TailnetError.signedOut }
        let credential: TailnetCredential?
        if binding.hasPrefix("oauth:") {
            do { credential = try await secrets.tailnetCredential() }
            catch { throw TailnetError.keychain }
            guard let credential, binding == "oauth:\(credential.clientID)" else { throw TailnetError.keychain }
        } else { credential = nil }
        try Task.checkCancellation()
        let result = try await read(credential)
        guard result.binding == binding else { throw TailnetError.changed }
        try Task.checkCancellation()
        return result
    }

    private func fail(_ failure: Error) {
        clear()
        if !Task.isCancelled { error = failure as? TailnetError ?? .network }
    }

    func refresh() async {
        if busy {
            // A replacement page can arrive before the previous operation has unwound.
            let entry = generation
            for await pending in Observations({ self.busy }) {
                if !pending { break }
            }
            guard entry == generation, snapshot == nil, error == nil else { return }
        }
        guard !Task.isCancelled, binding != nil, !busy else { return }
        busy = true
        defer { busy = false }
        clear()
        let page = generation
        do {
            let result = try await current()
            if generation == page { snapshot = result }
        } catch { if generation == page { fail(error) } }
    }

    func fresh(_ node: TailnetDevice, at now: ContinuousClock.Instant = .now) -> HostAvailability? {
        guard case let .available(result) = outcomes[node.id], result.expires > now else { return nil }
        return result
    }

    // Revalidate scope and the selected device before each network action. Never enumerate ports or peers.
    func act(on node: TailnetDevice, in model: Workspace, connect: Bool,
             check: @MainActor (String, Fingerprint?) async throws -> HostAvailability = {
                 try await HostAvailability.check($0, expected: $1)
             }) async {
        guard !busy, !model.demo, model.canUseDirectory, let address = node.endpoint,
              snapshot?.devices.contains(node) == true else { return }
        let previous = fresh(node)
        if connect && previous == nil { return }
        busy = true
        checking = node.id
        error = nil
        let page = generation
        defer { busy = false; checking = nil }
        do {
            let latest = try await current()
            guard generation == page else { return }
            guard latest.devices.contains(node) else { clear(); snapshot = latest; error = .changed; return }
            let checked = Dictionary(uniqueKeysWithValues: (snapshot?.devices ?? []).compactMap {
                outcomes[$0.id] == nil ? nil : ($0.id, $0)
            })
            let unchanged = Set(latest.devices.filter { checked[$0.id] == $0 }.map(\.id))
            outcomes = outcomes.filter { unchanged.contains($0.key) }
            snapshot = latest
            let pins = try await model.pairingStore.pins()
            guard generation == page, !Task.isCancelled, model.canUseDirectory else { return }
            model.pins = pins
            let record = try model.tailnetMatch(node, pins: pins, peer: connect ? previous?.peer : nil)
            if connect, let previous {
                guard previous.expires > .now else { outcomes[node.id] = nil; return }
                try model.requestTailnet(node, address: address, record: record, expected: previous.peer)
                clear()
                return
            }
            outcomes[node.id] = nil
            let result = try await check(address, record.flatMap { pins[$0.id] })
            guard generation == page, !Task.isCancelled, model.canUseDirectory,
                  snapshot?.devices.contains(node) == true else { return }
            _ = try model.tailnetMatch(node, pins: pins, peer: result.peer)
            outcomes[node.id] = .available(result)
        } catch let issue as Problem {
            if generation == page && !Task.isCancelled { outcomes[node.id] = .failed(issue) }
        } catch { if generation == page { fail(error) } }
    }
}

extension Workspace {
    var canUseDirectory: Bool {
        !demo && section == .tailscale && library.roles.controller && !storageError &&
            !pairingByCode && session.target == nil && panel == nil
    }

    func tailnetMatch(_ node: TailnetDevice, pins: [UUID: Fingerprint], peer: Fingerprint?) throws -> Computer? {
        let matches = library.computers.filter { record in
            record.addresses.compactMap(TailnetDevice.address).contains(where: node.addresses.contains) ||
                (peer != nil && pins[record.id] == peer)
        }
        guard matches.count <= 1 else { throw Problem.duplicatePeer }
        if let record = matches.first, let pinned = pins[record.id], let peer, pinned != peer {
            throw Problem.changedPeer
        }
        return matches.first
    }

    fileprivate func requestTailnet(_ node: TailnetDevice, address: String, record: Computer?,
                                     expected: Fingerprint) throws {
        guard canUseDirectory, let kind = node.desktop, node.endpoint == address else { throw Problem.busy }
        var target = record ?? Computer(name: node.name, addresses: [address], kind: kind)
        guard target.valid else { throw Problem.invalidCode }
        if record == nil { saveComputer(target) }
        else { navigate(.all); selection = target.id }
        // Do not overwrite manual routes, favorites or nicknames. This attempt uses only the checked node.
        target.addresses = [address]
        guard !storageError, let key = session.begin(target.id, preferences: target.picture ?? library.defaults)
        else { throw Problem.secureStore }
        startViewer(target, token: key, expectedPeer: expected)
    }
}
