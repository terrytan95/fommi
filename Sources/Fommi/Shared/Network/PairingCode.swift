import Foundation
import Network
import Security

// A QR ticket only redeems a short-lived invitation. It grants no media or input.
struct PairingCode: Codable {
    static let port: UInt16 = 49272
    static let lifetime = 120
    private static let prefix = "FOMMI1:"
    let name: String
    let kind: DeviceKind
    let addresses: [String]
    let fingerprint: Data
    let ticket: Data
    let expires: Int64

    init(name: String, kind: DeviceKind, addresses: [String], host: Fingerprint, now: Date = .now) throws {
        var random = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess else { throw Problem.identity }
        self.name = name
        self.kind = kind
        self.addresses = addresses
        fingerprint = host.bytes
        ticket = Data(random)
        expires = Int64(now.timeIntervalSince1970) + Int64(Self.lifetime)
        try validate(at: now)
    }

    func text() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Self.prefix + (try encoder.encode(self)).base64EncodedString()
    }

    static func read(_ text: String, now: Date = .now) throws -> Self {
        guard text.utf8.count <= 1024, text.hasPrefix(prefix),
              let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
              let code = try? JSONDecoder().decode(Self.self, from: data) else { throw Problem.invalidCode }
        try code.validate(at: now)
        return code
    }

    // QR scanning never follows a URL, resolves arbitrary DNS or uses a caller-supplied port.
    static func local(_ value: String) -> Bool {
        guard !value.contains("%") else { return false }
        if let ip = IPv4Address(value) {
            let b = ip.rawValue
            return b[0] == 10 || b[0] == 172 && (16...31).contains(b[1])
                || b[0] == 192 && b[1] == 168 || b[0] == 100 && (64...127).contains(b[1])
        }
        return IPv6Address(value).map { $0.rawValue[0] & 0xfe == 0xfc } ?? false
    }

    func validate(at now: Date) throws {
        let time = Int64(now.timeIntervalSince1970)
        guard time < expires, expires <= time + Int64(Self.lifetime + 30),
              fingerprint.count == 32, ticket.count == 32, name.utf8.count <= 96,
              (1...4).contains(addresses.count), addresses.allSatisfy(Self.local),
              Computer(name: name, addresses: addresses, kind: kind).valid else { throw Problem.invalidCode }
    }
}

extension Workspace {
    func pair(_ text: String, open: (String, DeviceIdentity) throws -> Link = {
        try Link(address: $0, port: PairingCode.port, device: $1)
    }) async throws {
        guard !accessLocked, !demo, !pairingByCode, deletingDevice == nil, session.target == nil else { throw Problem.busy }
        guard !storageError else { throw Problem.secureStore }
        let code = try PairingCode.read(text)
        pairingByCode = true
        defer { pairingByCode = false }
        let local = try await pairingStore.identity()
        guard try local.credentials().fingerprint.bytes != code.fingerprint else { throw Problem.sameDevice }
        let known = try await pairingStore.pins()
        let id = known.first(where: { $0.value.bytes == code.fingerprint })?.key ?? UUID()
        var failure = Problem.unreachable
        let budget = DialBudget()
        for (index, address) in code.addresses.enumerated() {
            try Task.checkCancellation()
            guard !accessLocked else { throw Problem.cancelled }
            try code.validate(at: .now)
            if let existing = library.computer(id), existing.addresses.count == 8,
               !existing.addresses.contains(address) { failure = .fullAddressList; continue }
            let peer: Fingerprint
            var sent = false
            do {
                let channel = try open(address, local)
                defer { channel.close() }
                peer = try await withTaskCancellationHandler {
                    let verified = try await channel.start(timeout: budget.timeout(remaining: code.addresses.count - index))
                    guard verified.bytes == code.fingerprint else { throw Problem.changedPeer }
                    try Task.checkCancellation()
                    guard !accessLocked else { throw Problem.cancelled }
                    try code.validate(at: .now)
                    sent = true
                    channel.send(Packet(type: .pair, ticket: code.ticket))
                    guard try await channel.read().type == .paired else { throw Problem.invalidCode }
                    return verified
                } onCancel: {
                    Task { @MainActor in channel.close(.cancelled) }
                }
            } catch let problem as Problem where !sent && problem.permitsRelayFallback {
                if problem != .unreachable { failure = problem }
                continue
            }
            try Task.checkCancellation()
            guard session.target == nil, !storageError else { throw Problem.busy }
            try code.validate(at: .now)
            try await saveVerified(peer, id: id, name: code.name, kind: code.kind,
                                   addresses: code.addresses, connected: address)
            return
        }
        throw failure
    }

    // Only a live TLS peer can reach this commit point. A cable supplies candidates, not a verified LAN route.
    func saveVerified(_ peer: Fingerprint, id: UUID, name: String, kind: DeviceKind,
                      addresses: [String], connected: String? = nil) async throws {
        try Task.checkCancellation()
        guard !accessLocked, !demo, !storageError, deletingDevice == nil, session.target == nil else { throw Problem.busy }
        var record = library.computer(id) ?? Computer(id: id, name: name, addresses: addresses, kind: kind)
        if let connected {
            record.addresses = [connected] + record.addresses.filter { $0 != connected }
        }
        let others = addresses.filter { !record.addresses.contains($0) }
        record.addresses += others.prefix(max(0, 8 - record.addresses.count))
        guard record.valid else { throw Problem.invalidCode }
        try await pairingStore.remember(peer, for: id)
        pins[id] = peer
        saveComputer(record)
    }
}
