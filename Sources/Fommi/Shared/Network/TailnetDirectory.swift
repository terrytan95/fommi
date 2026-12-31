import Foundation
import Observation
import Security

protocol TailnetSecrets: Actor {
    func tailnetCredential() throws -> TailnetCredential?
    func storeTailnet(_ credential: TailnetCredential?) throws
}

extension DeviceKeychain: TailnetSecrets {}

struct HostAvailability: Sendable {
    static let lifetime: Duration = .seconds(30)
    let address: String
    let peer: Fingerprint
    let control: Bool
    let expires: ContinuousClock.Instant

    // A one-use identity keeps a status check independent of enrollment and the controller's key.
    @MainActor static func check(_ address: String, expected: Fingerprint?, timeout: Duration = .seconds(7),
                                 open: (String, DeviceIdentity) throws -> Link = {
                                     try Link(address: $0, device: $1)
                                 }) async throws -> Self {
        guard TailnetDevice.address(address) == address else { throw Problem.noRoute }
        return try await probe(address, expected: expected, timeout: timeout, open: open)
    }

    @MainActor static func probe(_ address: String, expected: Fingerprint?, timeout: Duration = .seconds(7),
                                 open: (String, DeviceIdentity) throws -> Link) async throws -> Self {
        guard Computer.endpoints(address) == [address] else { throw Problem.noRoute }
        try Task.checkCancellation()
        let channel = try open(address, DeviceIdentity())
        defer { channel.close() }
        return try await withTaskCancellationHandler {
            let peer = try await channel.start(timeout: timeout)
            if let expected, expected != peer { throw Problem.changedPeer }
            try Task.checkCancellation()
            channel.arm(for: .seconds(3))
            channel.send(Packet(type: .availability))
            let reply = try await channel.read()
            if reply.type == .busy { throw Problem.busy }
            guard reply.type == .availabilityReply, let control = reply.control else { throw Problem.incompatible }
            return Self(address: address, peer: peer, control: control, expires: .now + lifetime)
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
    private let node: (any TailnetNode)?
    private(set) var signingIn = false
    var embedded: Bool { binding?.hasPrefix("embedded:") == true }
    private let read: @Sendable (TailnetCredential?) async throws -> TailnetSnapshot
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopping: Task<Void, Never>?
    private(set) var snapshot: TailnetSnapshot?
    private(set) var binding: String?
    private(set) var error: TailnetError?
    private(set) var busy = false
    private(set) var checking: String?
    private(set) var outcomes: [String: Outcome] = [:]

    init(store: UserDefaults?, secrets: any TailnetSecrets = DeviceKeychain.shared,
         node: (any TailnetNode)? = nil,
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
        #if os(iOS)
        self.node = store == nil ? nil : (node ?? MobileTailnet.shared)
        #else
        self.node = node
        #endif
        binding = store?.string(forKey: Self.key)
    }

    func clear() {
        generation += 1
        snapshot = nil
        outcomes = [:]
        error = nil
    }

    func suspend() {
        clear()
        if let node, embedded || signingIn {
            let previous = stopping
            stopping = Task {
                await previous?.value
                try? await node.stop(forget: false)
            }
        }
    }

    func unlink() async {
        guard let store, !busy else { return }
        busy = true
        defer { busy = false }
        clear()
        if embedded {
            do {
                guard let node else { throw TailnetError.keychain }
                await stopping?.value
                try await node.stop(forget: true)
            } catch { self.error = .keychain; return }
        } else if binding?.hasPrefix("oauth:") == true {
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

    func signIn(present: (URL) -> Void) async {
        guard let store, !busy, binding == nil || embedded else { return }
        busy = true
        signingIn = true
        defer { busy = false; signingIn = false }
        clear()
        let page = generation
        do {
            let result = try await nodeDirectory(interactive: true) { url in
                if self.generation == page { present(url) }
            }
            try Task.checkCancellation()
            guard generation == page else { throw CancellationError() }
            guard binding == nil || binding == result.binding else { throw TailnetError.changed }
            store.set(result.binding, forKey: Self.key)
            binding = result.binding
            snapshot = result
        } catch {
            if generation == page { fail(error) }
            try? await node?.stop(forget: false)
        }
    }

    private func nodeDirectory(interactive: Bool = false, present: (URL) -> Void = { _ in }) async throws -> TailnetSnapshot {
        guard let node else { throw TailnetError.reauthenticate }
        await stopping?.value
        let deadline = ContinuousClock.now + .seconds(interactive ? 180 : 8)
        var shown = false
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let state = try await node.status()
            try Task.checkCancellation()
            switch try NodeStatus.decode(state) {
            case .ready(let directory): return directory
            case .pendingApproval: throw TailnetError.awaitingApproval
            case .starting: break
            case .needsLogin(let url):
                guard interactive else { throw TailnetError.reauthenticate }
                if let url, !shown { present(url); shown = true }
            }
            try await Task.sleep(for: .milliseconds(shown ? 900 : 300))
        }
        throw shown ? TailnetError.authorizationFailed : TailnetError.network
    }

    private func current() async throws -> TailnetSnapshot {
        guard let binding, store != nil else { throw TailnetError.signedOut }
        if embedded {
            let result = try await nodeDirectory()
            guard result.binding == binding else { throw TailnetError.changed }
            return result
        }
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
        guard case let .available(result) = outcomes[node.id], result.expires > now,
              node.addresses.contains(result.address), snapshot?.devices.contains(node) == true else { return nil }
        return result
    }

    func savedRoutes(for addresses: [String]) async throws -> [String: TailnetRoute] {
        guard embedded, addresses.contains(where: { TailnetDevice.address($0) != nil }) else { return [:] }
        let latest: TailnetSnapshot
        let account = binding
        do { latest = try await current() }
        catch TailnetError.network where binding == account && !Task.isCancelled { return [:] }
        catch TailnetError.keychain { throw Problem.secureStore }
        catch { throw Problem.cancelled }
        guard binding == latest.binding, !Task.isCancelled else { throw Problem.cancelled }
        var routes = [String: TailnetRoute]()
        for address in addresses {
            guard let literal = TailnetDevice.address(address) else { continue }
            let eligible = latest.devices.filter { $0.endpoint != nil && $0.addresses.contains(literal) }
            guard eligible.count == 1, let peer = eligible.first else { continue }
            routes[address] = TailnetRoute(binding: latest.binding, peer: peer.id, address: literal)
        }
        return routes
    }

    func relay(for route: TailnetRoute) async throws -> TailnetRelay {
        guard embedded, let node, binding == route.binding else { throw Problem.noRoute }
        try Task.checkCancellation()
        var ticket = Data(count: 32)
        let status = ticket.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Problem.identity }
        let port = try await node.relay(binding: route.binding, peer: route.peer, address: route.address, ticket: ticket)
        try Task.checkCancellation()
        guard binding == route.binding, port != 0 else { throw Problem.noRoute }
        return TailnetRelay(port: port, ticket: ticket)
    }

    func ownsRoute(_ path: TailnetRoute) async -> Bool {
        guard embedded, binding == path.binding, let latest = try? await current(),
              !Task.isCancelled, binding == path.binding else { return false }
        return latest.ownPeer(at: path.address)?.id == path.peer
    }

    // Revalidate scope and the selected device before each network action. Never enumerate ports or peers.
    func act(on node: TailnetDevice, in model: Workspace, connect: Bool,
             check: (@MainActor (String, Fingerprint?) async throws -> HostAvailability)? = nil) async {
        guard !busy, !model.demo, model.canUseDirectory, node.endpoint != nil,
              snapshot?.devices.contains(node) == true else { return }
        let previous = fresh(node)
        if connect && previous == nil && !node.sameAccount { return }
        if !connect || previous == nil { outcomes[node.id] = nil }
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
            func route(_ address: String) -> TailnetRoute? {
                latest.isEmbedded ? TailnetRoute(binding: latest.binding, peer: node.id, address: address) : nil
            }
            if connect, let previous {
                guard previous.expires > .now else { outcomes[node.id] = nil; return }
                try model.requestTailnet(node, address: previous.address, record: record,
                                         expected: previous.peer, route: route(previous.address))
                clear()
                return
            }
            let expected = record.flatMap { pins[$0.id] }
            let budget = DialBudget()
            for (index, address) in node.addresses.enumerated() {
                guard generation == page, !Task.isCancelled, model.canUseDirectory else { return }
                let remaining = node.addresses.count - index
                let result: HostAvailability
                do {
                    if let check {
                        result = try await check(address, expected)
                    } else if let path = route(address) {
                        guard ContinuousClock.now < budget.deadline else { throw Problem.unreachable }
                        let tunnel = try await relay(for: path)
                        guard generation == page, !Task.isCancelled, model.canUseDirectory else { return }
                        let timeout = try budget.timeout(remaining: remaining)
                        result = try await HostAvailability.check(address, expected: expected, timeout: timeout) { _, identity in
                            try tunnel.open(identity)
                        }
                    } else {
                        result = try await HostAvailability.check(address, expected: expected,
                                                                  timeout: budget.timeout(remaining: remaining))
                    }
                } catch let problem as Problem where remaining > 1 && problem.permitsRelayFallback {
                    continue
                }
                guard generation == page, !Task.isCancelled, model.canUseDirectory,
                      result.address == address, result.expires > .now else { return }
                let matched = try model.tailnetMatch(node, pins: pins, peer: result.peer)
                if connect {
                    try model.requestTailnet(node, address: address, record: matched,
                                             expected: result.peer, route: route(address))
                    clear()
                    return
                }
                outcomes[node.id] = .available(result)
                return
            }
        } catch let issue as Problem {
            if generation == page && !Task.isCancelled { outcomes[node.id] = .failed(issue) }
        } catch { if generation == page { fail(error) } }
    }
}

extension Workspace {
    var canUseDirectory: Bool {
        !accessLocked && !demo && section == .tailscale && library.roles.controller && !storageError &&
            !pairingByCode && deletingDevice == nil && session.target == nil && panel == nil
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
                                     expected: Fingerprint, route: TailnetRoute?) throws {
        guard canUseDirectory, let kind = node.desktop, node.endpoint != nil,
              node.addresses.contains(address) else { throw Problem.busy }
        var target = record ?? Computer(name: node.name, addresses: [address], kind: kind)
        guard target.valid else { throw Problem.invalidCode }
        if record == nil { saveComputer(target) }
        else { navigate(.all); selection = target.id }
        // Do not overwrite manual routes, favorites or nicknames. This attempt uses only the checked node.
        target.addresses = [address] + node.addresses.filter { $0 != address }
        guard !storageError, let key = session.begin(target.id, preferences: target.picture ?? library.defaults)
        else { throw Problem.secureStore }
        startViewer(target, token: key, expectedPeer: expected, route: route)
    }
}
