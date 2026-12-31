import CryptoKit
import Foundation
import Network
import Security

enum FommiTLS {
    static let application = "fommi/1"
    static let io = DispatchQueue(label: "dev.terrytan.Fommi.network", qos: .userInitiated)

    static func parameters(_ device: DeviceIdentity) throws -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        try configure(options, device: device, pin: nil)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        return NWParameters(tls: tls, tcp: tcp)
    }

    static func configure(_ options: sec_protocol_options_t, device: DeviceIdentity, pin: Fingerprint?) throws {
        let credentials = try device.credentials()
        guard let identity = sec_identity_create(credentials.identity) else { throw Problem.identity }
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        if pin == nil { sec_protocol_options_add_tls_application_protocol(options, application) }
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_local_identity(options, identity)
        sec_protocol_options_set_challenge_block(options, { _, complete in
            complete(identity)
        }, io)
        // Both endpoints use a self-signed device certificate. This check only admits a
        // candidate to the pairing UI. Require a pin, an explicit comparison or a channel-bound code.
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let reference = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(reference) as? [SecCertificate],
                  chain.count == 1, let leaf = chain.first, let actual = try? Fingerprint(certificate: leaf),
                  pin == nil || pin == actual
            else { complete(false); return }
            complete(true)
        }, io)
    }

    static func peer(_ connection: NWConnection) throws -> Fingerprint {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
              let name = sec_protocol_metadata_copy_negotiated_protocol(tls.securityProtocolMetadata)
        else { throw Problem.incompatible }
        defer { free(UnsafeMutableRawPointer(mutating: name)) }
        guard String(cString: name) == application else { throw Problem.incompatible }
        var certificate: SecCertificate?
        let found = sec_protocol_metadata_access_peer_certificate_chain(tls.securityProtocolMetadata) { entry in
            certificate = sec_certificate_copy_ref(entry).takeRetainedValue()
        }
        guard found, let certificate else { throw Problem.identity }
        return try Fingerprint(certificate: certificate)
    }
}

// The controller commits before the host chooses its challenge. Both contributions
// belong to this inner TLS connection, including when a bridge carries it.
struct RequestCheck {
    private let binding: Data
    let nonce: Data

    init(_ connection: NWConnection, name: String) throws {
        let label = "EXPORTER-Fommi-Attended-Request-v1"
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
              let data = sec_protocol_metadata_create_secret(tls.securityProtocolMetadata, label.utf8.count, label, 32),
              (data as DispatchData).count == 32 else { throw Problem.identity }
        binding = Data(data as DispatchData) + Data(SHA256.hash(data: Data(name.utf8)))
        nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    func commitment(_ controller: Data) -> Data {
        Data(SHA256.hash(data: Data("Fommi commit v1".utf8) + binding + controller))
    }

    func number(controller: Data, host: Data) -> String {
        let digest = SHA256.hash(data: Data("Fommi display v1".utf8) + binding + controller + host)
        let number = digest.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } % 100_000_000
        return String(format: "%04d %04d", Int(number / 10_000), Int(number % 10_000))
    }
}

// Reserve time for later addresses without shortening a single-route handshake.
struct DialBudget {
    let deadline = ContinuousClock.now + .seconds(14)

    func timeout(remaining: Int) throws -> Duration {
        let time = deadline - .now
        guard time > .zero else { throw Problem.unreachable }
        return min(time / remaining, .seconds(remaining == 1 ? 7 : 3))
    }
}

@MainActor
final class Link {
    let connection: NWConnection
    var circuit: SessionCircuit?
    private var ready: CheckedContinuation<Fingerprint, Error>?
    private var timer: Task<Void, Never>?
    private var deadline = ContinuousClock.now
    private var expiry = Problem.timeout
    private var queued = 0
    private var queuedImages = 0
    private var queuedAudio = 0
    private(set) var closed: Problem?
    var onClose: ((Problem) -> Void)?

    var localPort: NWEndpoint.Port? {
        guard case let .hostPort(_, port) = connection.currentPath?.localEndpoint else { return nil }
        return port
    }
    var remote: NWEndpoint? { connection.currentPath?.remoteEndpoint }
    var embedded = false

    var selectedPort: UInt16? {
        guard case let .hostPort(_, port) = connection.currentPath?.remoteEndpoint else { return nil }
        return port.rawValue
    }

    var selectedAddress: String? {
        Self.address(remote)
    }

    static func address(_ endpoint: NWEndpoint?) -> String? {
        guard case let .hostPort(host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let ip): return IPv4Address(ip.rawValue)?.debugDescription
        case .ipv6(let ip): return IPv6Address(ip.rawValue)?.debugDescription
        default: return nil
        }
    }

    init(_ connection: NWConnection) { self.connection = connection }

    convenience init(address: String, port: UInt16 = Packet.port, device: DeviceIdentity) throws {
        guard let port = NWEndpoint.Port(rawValue: port) else { throw Problem.unreachable }
        let parameters = try FommiTLS.parameters(device)
        self.init(NWConnection(host: .init(address), port: port, using: parameters))
    }

    func start(timeout: Duration = .seconds(7)) async throws -> Fingerprint {
        if let closed { throw closed }
        arm(for: timeout, problem: .unreachable)
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.stateChanged(state) }
        }
        return try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            connection.start(queue: FommiTLS.io)
        }
    }

    private func stateChanged(_ state: NWConnection.State) {
        guard closed == nil else { return }
        switch state {
        case .ready:
            do {
                let fingerprint = try FommiTLS.peer(connection)
                let continuation = ready
                ready = nil
                arm(for: .seconds(10))
                continuation?.resume(returning: fingerprint)
            } catch { close(error as? Problem ?? .identity) }
        case .failed(let error), .waiting(let error):
            if connection.currentPath?.unsatisfiedReason == .localNetworkDenied { close(.localNetwork) }
            else { close(ready == nil ? .lost : Self.classify(error)) }
        case .cancelled: close(.lost)
        default: break
        }
    }

    static func classify(_ error: NWError) -> Problem {
        switch error {
        case .tls: .identity
        case .dns: .nameResolution
        case .posix(.ECONNREFUSED): .portClosed
        case .posix(.EACCES), .posix(.EPERM): .localNetwork
        case .posix(.ECANCELED): .cancelled
        case .posix(.ENETDOWN), .posix(.ENETUNREACH), .posix(.EHOSTUNREACH): .noRoute
        default: .unreachable
        }
    }

    // A single sleeper per socket. Incoming input and TCP activity never extend a media lease.
    func arm(for duration: Duration, problem: Problem = .timeout) {
        guard closed == nil else { return }
        let next = ContinuousClock.now + duration
        if next < deadline { timer?.cancel(); timer = nil }
        deadline = next
        expiry = problem
        guard timer == nil else { return }
        timer = Task { [weak self] in
            while let until = self?.deadline {
                do { try await Task.sleep(until: until, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if self.deadline <= .now { self.close(self.expiry); return }
            }
        }
    }

    // A suspended app can resume before the socket's timer task runs.
    func checkDeadline(at now: ContinuousClock.Instant = .now) throws {
        if let closed { throw closed }
        if now >= deadline { throw expiry }
    }

    // The existing sleeper checks the new deadline when it wakes.
    func extendApprovalForFirstPull() { deadline += .seconds(10) }

    func close(_ reason: Problem = .ended) {
        guard closed == nil else { return }
        closed = reason
        timer?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        circuit?.stop()
        circuit = nil
        ready?.resume(throwing: reason)
        ready = nil
        let callback = onClose
        onClose = nil
        callback?(reason)
    }

    func sendFile(_ message: FileMessage) -> Bool {
        guard closed == nil, queued < 64 else { return false }
        send(Packet(type: .file, file: message))
        return closed == nil
    }

    func send(_ header: Packet, body: Data? = nil, thenClose: Bool = false) {
        guard closed == nil else { return }
        let audio = header.type == .audio
        let image = header.type == .frame
        if audio && (queuedAudio >= 3 || queued >= 90) { return }
        guard queued < 96, !image || queuedImages < 5,
              let data = try? header.encode(body: body) else { close(.lost); return }
        if audio { queuedAudio += 1 }
        if image { queuedImages += 1 }
        queued += 1
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.queued -= 1
                if audio { self.queuedAudio -= 1 }
                if image { self.queuedImages -= 1 }
                if error != nil { self.close(.lost) }
                else if thenClose { self.close() }
            }
        })
    }

    func read() async throws -> Packet {
        let count = try await exact(4).reduce(0) { ($0 << 8) | Int($1) }
        guard (1...Packet.maxHeader).contains(count) else { throw Problem.incompatible }
        return try Packet.parse(await exact(count))
    }

    func readImage(_ packet: Packet) async throws -> Data {
        guard packet.type == .frame, let count = packet.size,
              (1...Packet.maxImage).contains(count) else { throw Problem.incompatible }
        return try await exact(count)
    }

    func readAudio(_ packet: Packet) async throws -> Data {
        guard packet.type == .audio, let count = packet.size, count.isMultiple(of: 2),
              (2...SystemAudioBuffer.maxBytes).contains(count) else { throw Problem.incompatible }
        return try await exact(count)
    }

    private func exact(_ count: Int) async throws -> Data {
        var result = Data()
        while result.count < count {
            if let closed { throw closed }
            let remaining = count - result.count
            let chunk: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: min(remaining, 64 * 1024),
                                   maximumLength: remaining) { data, _, _, _ in
                    continuation.resume(returning: data)
                }
            }
            guard let chunk, !chunk.isEmpty else { throw closed ?? .lost }
            if result.isEmpty && chunk.count == count {
                if let closed { throw closed }
                return chunk
            }
            if result.isEmpty { result.reserveCapacity(count) }
            result.append(chunk)
        }
        if let closed { throw closed }
        return result
    }
}
