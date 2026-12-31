import Foundation
import Network
import Observation
#if os(macOS)
import FommiCode
#elseif os(iOS)
import UIKit
#endif

extension NWEndpoint {
    var codeName: String? {
        guard case let .service(name, type, domain, _) = self,
              type == PairDigits.service || type == PairDigits.service + ".",
              domain == "local." || domain == "local" || domain.isEmpty,
              !name.trimmingCharacters(in: .whitespaces).isEmpty, name.utf8.count <= 63,
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return name
    }
}

enum PairDigits {
    static let service = "_fommi-code._tcp"

    // A peer-supplied name is a single display label, never a trust key.
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 96 &&
            name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
            name.unicodeScalars.allSatisfy { scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator: false
                default: true
                }
            }
    }

    @MainActor static var localDeviceName: String {
        #if os(macOS)
        let name = HostName.local ?? PairingInvite.computerName
        let fallback = "Mac"
        #else
        let name = UIDevice.current.name
        let fallback = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return validName(label) ? label : fallback
    }

    // A Bonjour connection may otherwise select an unpersistable link-local IPv6
    // address even when the same host also advertises a private IPv4 address.
    @MainActor static func dialNearby(_ device: DeviceIdentity,
                                     connect: (NWParameters) async throws -> (Link, Fingerprint)) async throws -> (Link, Fingerprint) {
        func parameters(_ version: NWProtocolIP.Options.Version) throws -> NWParameters {
            let result = try FommiTLS.parameters(device)
            guard let ip = result.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options else {
                throw Problem.incompatible
            }
            ip.version = version
            return result
        }
        return try await dial({ try await connect(parameters(.v4)) },
                              fallback: { try await connect(parameters(.v6)) })
    }

    // Never switch routes once a peer has been identified or any proof has been sent.
    @MainActor static func dial(_ primary: () async throws -> (Link, Fingerprint),
                                fallback: () async throws -> (Link, Fingerprint)) async throws -> (Link, Fingerprint) {
        do { return try await primary() }
        catch let problem as Problem where problem.permitsRelayFallback {
            try Task.checkCancellation()
            return try await fallback()
        }
    }

    static func valid(_ text: String) -> Bool {
        text.utf8.count == 6 && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    // Keep 0s when a code crosses the clipboard or comes from a hardware keyboard.
    static func normalized(_ text: String) -> String? {
        let digits = text.filter { $0 != " " && $0 != "-" }
        guard digits.utf8.count <= 6, digits.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return digits
    }
}

// One actor owns one RFC 9807 exchange. Expensive work stays off the UI actor.
actor CodeExchange {
    private var handle: UInt = 0
    private let limit = Int(FOMMI_PROOF_MAX)

    deinit { if handle != 0 { FommiCodeClose(handle) } }

    func begin(_ digits: String, peers: Comparison, replyingTo first: Data? = nil) throws -> Data {
        let host = peers.host.bytes, client = peers.controller.bytes
        guard handle == 0, PairDigits.valid(digits), host.count == 32, client.count == 32,
              first == nil || (1...limit).contains(first?.count ?? 0) else { throw Problem.invalidCode }
        var out = [UInt8](repeating: 0, count: limit)
        var size: Int32 = 0
        handle = host.withUnsafeBytes { hostBytes in
            client.withUnsafeBytes { clientBytes in
                (first ?? Data()).withUnsafeBytes { proof in
                    FommiCodeBegin(Array(digits.utf8), hostBytes.baseAddress, clientBytes.baseAddress,
                                   first == nil ? nil : proof.baseAddress, Int32(proof.count), &out, &size)
                }
            }
        }
        guard handle != 0, (1...limit).contains(Int(size)) else { throw Problem.invalidCode }
        return Data(out.prefix(Int(size)))
    }

    func finish(_ data: Data) throws -> Data {
        guard handle != 0, (1...limit).contains(data.count) else { throw Problem.invalidCode }
        defer { FommiCodeClose(handle); handle = 0 }
        var out = [UInt8](repeating: 0, count: limit)
        let size = data.withUnsafeBytes { FommiCodeFinish(handle, $0.baseAddress, Int32($0.count), &out) }
        guard (0...limit).contains(Int(size)) else { throw Problem.invalidCode }
        return Data(out.prefix(Int(size)))
    }
}

private extension Link {
    func startForCode() async throws -> Fingerprint {
        try await withTaskCancellationHandler {
            try await start()
        } onCancel: {
            Task { @MainActor in self.close(.cancelled) }
        }
    }
}

struct CodeGrant {
    let channel: Link
    let peers: Comparison
    let offer: Packet

    fileprivate init(_ channel: Link, _ peers: Comparison, _ offer: Packet) {
        self.channel = channel
        self.peers = peers
        self.offer = offer
    }
}

struct CodeAttempt {
    let address: String
    let service: NWEndpoint?
    let trust: Bool
    let result: Task<Void, Error>
}

#if os(iOS)
@MainActor private final class ApprovalBackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Fommi pairing") { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

extension Workspace {
    func submitCode(_ digits: String, address: String, nearby: NWEndpoint?, trust: Bool, port: UInt16 = Packet.port) {
        guard codeAttempt == nil, panel == .computer(nil), !accessLocked else { return }
        let result = Task {
            try Task.checkCancellation()
            defer { if controllerInactive { tailnet.suspend() } }
            try await joinWithCode(digits, address: address, nearby: nearby, trust: trust, port: port)
        }
        codeAttempt = CodeAttempt(address: address, service: nearby, trust: trust, result: result)
    }

    // An advertisement only locates a candidate. Validate the code on this very TLS
    // connection, including both certificate identities, before saving or streaming.
    func joinWithCode(_ digits: String, address: String, nearby: NWEndpoint? = nil, trust: Bool = false,
                      port: UInt16 = Packet.port) async throws {
        guard PairDigits.valid(digits) else { throw Problem.invalidCode }
        guard !accessLocked, !demo, !pairingByCode, deletingDevice == nil, session.target == nil,
              panel == .computer(nil) else { throw Problem.busy }
        guard !storageError else { throw Problem.secureStore }
        guard library.roles.controller else { throw Problem.chooseController }
        pairingByCode = true
        defer { pairingByCode = false; trustChallenge = nil }
        let device = try await pairingStore.identity()
        let known = try await pairingStore.pins()
        let client = try device.credentials().fingerprint
        try Task.checkCancellation()
        guard panel == .computer(nil) else { throw Problem.cancelled }

        let channel: Link
        let host: Fingerprint
        var relayAddress: String?
        let name: String
        if let nearby {
            guard let label = nearby.codeName else { throw Problem.invalidCode }
            (channel, host) = try await PairDigits.dialNearby(device) { parameters in
                guard !accessLocked else { throw Problem.cancelled }
                let candidate = Link(NWConnection(to: nearby, using: parameters))
                return try await (candidate, candidate.startForCode())
            }
            name = label
        } else {
            guard Computer.endpoints(address) == [address] else { throw Problem.invalidCode }
            name = Computer.suggestedName(for: address)
            func direct() async throws -> (Link, Fingerprint) {
                try Task.checkCancellation()
                guard !accessLocked else { throw Problem.cancelled }
                let link = try Link(address: address, port: port, device: device)
                return try await (link, link.startForCode())
            }
            if port == Packet.port, let route = try await tailnet.savedRoutes(for: [address])[address] {
                (channel, host) = try await PairDigits.dial({
                    guard !accessLocked else { throw Problem.cancelled }
                    let relay = try await tailnet.relay(for: route)
                    try Task.checkCancellation()
                    guard !accessLocked else { throw Problem.cancelled }
                    let link = try relay.open(device)
                    let peer = try await link.startForCode()
                    relayAddress = route.address
                    return (link, peer)
                }, fallback: {
                    guard tailnet.binding == route.binding else { throw Problem.noRoute }
                    return try await direct()
                })
            } else {
                (channel, host) = try await direct()
            }
        }
        var handedOff = false
        defer { if !handedOff { channel.close() } }
        let result = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            #if os(iOS)
            let background = trust ? ApprovalBackgroundTime() : nil
            defer { background?.end() }
            #endif
            guard host != client else { throw Problem.sameDevice }
            let target: String
            if nearby != nil {
                guard let ip = channel.selectedAddress, PairingCode.local(ip),
                      channel.selectedPort == Packet.port else { throw Problem.noRoute }
                target = ip
            } else { target = address }
            let matches = library.computers.filter { $0.addresses.contains(target) || known[$0.id] == host }
            guard matches.count <= 1 else { throw Problem.duplicatePeer }
            if let record = matches.first, let pin = known[record.id], pin != host { throw Problem.changedPeer }
            let id = known.first { $0.value == host }?.key ?? matches.first?.id ?? UUID()
            if let saved = library.computer(id), saved.addresses.count == 8,
               !saved.addresses.contains(target) { throw Problem.fullAddressList }
            let comparison = Comparison(host: host, controller: client)
            let exchange = CodeExchange()
            let start = try await exchange.begin(digits, peers: comparison)
            try Task.checkCancellation()
            guard panel == .computer(nil) else { throw Problem.cancelled }
            channel.send(Packet(type: .codeStart, ticket: start, trust: trust ? true : nil, video: VideoDecoder.preferred))
            let reply = try await channel.read()
            guard reply.type == .codeReply, let challenge = reply.ticket else { throw Problem.invalidCode }
            guard (reply.trust == true) == trust else { throw Problem.incompatible }
            let proof = try await exchange.finish(challenge)
            try Task.checkCancellation()
            guard panel == .computer(nil), !proof.isEmpty else { throw Problem.cancelled }
            let deviceName = trust && reply.acceptsDeviceName == true ? PairDigits.localDeviceName : nil
            channel.send(Packet(type: .codeProof, ticket: proof, deviceName: deviceName))
            let offer = try await channel.read()
            guard let choices = offer.pictureOffer, VideoDecoder.preferred.supports(offer.video ?? .jpeg),
                  choices.supports(library.computer(id)?.picture ?? library.defaults) else {
                throw offer.type == .denied ? Problem.invalidCode : Problem.pictureUnsupported
            }
            if trust {
                try Task.checkCancellation()
                trustChallenge = Comparison(host: host, controller: client, deviceName: deviceName)
                channel.arm(for: .seconds(65))
            }
            let grant = try await channel.read()
            guard grant.type == .grant, grant.control == true else { throw Problem.refused }
            return (id, target, comparison, offer)
        } onCancel: {
            Task { @MainActor in channel.close(.cancelled) }
        }
        let (id, target, peers, offer) = result
        // Approval can arrive while iOS has removed the sheet or is waiting for App Lock.
        if channel.closed == nil, controllerInactive || accessLocked {
            holdingCodeGrant = true
            channel.onClose = { [weak self] _ in self?.holdingCodeGrant = false }
            defer { channel.onClose = nil; holdingCodeGrant = false }
            for await waiting in Observations({ self.holdingCodeGrant && (self.controllerInactive || self.accessLocked) }) {
                if !waiting { break }
            }
        }
        try Task.checkCancellation()
        try channel.checkDeadline()
        guard !controllerInactive, panel == .computer(nil), library.roles.controller else { throw Problem.cancelled }
        try await saveVerified(peers.host, id: id, name: name, kind: .desktop,
                               addresses: [target], connected: target)
        guard !controllerInactive, !accessLocked, !Task.isCancelled, channel.closed == nil, library.roles.controller, !storageError,
              let computer = library.computer(id),
              let token = session.begin(id, preferences: computer.picture ?? library.defaults) else { throw Problem.cancelled }
        endpoint = relayAddress ?? channel.selectedAddress ?? target
        handedOff = true
        startViewer(computer, token: token, port: port, retryAvailable: false,
                    authorized: CodeGrant(channel, peers, offer))
    }
}
