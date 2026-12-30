import Foundation
import Network

// Only inter frames use the unreliable channel. Keep sync frames and large bodies on TLS.
struct BurstHeader: Codable, Sendable {
    static let chunk = 1050
    static let maximum = 96 * chunk
    let id: UInt32
    let bytes: Int
    var valid: Bool { id > 0 && (1...Self.maximum).contains(bytes) }
    var count: Int { (bytes + Self.chunk - 1) / Self.chunk }

    func fragments(_ data: Data) -> [Data] {
        guard valid, data.count == bytes else { return [] }
        return (0..<count).map { index in
            let offset = data.startIndex + index * Self.chunk
            var packet = withUnsafeBytes(of: id.bigEndian) { Data($0) }
            packet.append(UInt8(index))
            packet.append(data[offset..<min(offset + Self.chunk, data.endIndex)])
            return packet
        }
    }
}

struct BurstBuffer {
    private var chunks: [UInt32: [Int: Data]] = [:]
    private(set) var consumed: UInt32 = 0

    mutating func insert(_ data: Data) {
        guard (6...(BurstHeader.chunk + 5)).contains(data.count) else { return }
        let id = data.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let index = Int(data[data.startIndex + 4])
        guard id > consumed, id - consumed <= 5, index < 96 else { return }
        chunks[id, default: [:]][index] = Data(data.dropFirst(5))
    }

    mutating func take(_ header: BurstHeader) -> Data? {
        guard header.valid, header.id > consumed, header.id - consumed == 1,
              let set = chunks[header.id], set.count == header.count else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(header.bytes)
        for i in 0..<header.count {
            guard let part = set[i], part.count == min(BurstHeader.chunk, header.bytes - bytes.count) else { return nil }
            bytes.append(part)
        }
        chunks[header.id] = nil
        consumed = header.id
        return bytes
    }
}

// Session credentials never travel in the clear. Pin the peer already approved on
// this TLS link, then require proof of the one-use nonce delivered over that link.
@MainActor final class VideoLane {
    private var listener: NWListener?
    private var connection: NWConnection?
    private var timeout: Task<Void, Never>?
    private var sequence: UInt32 = 0
    private var buffer = BurstBuffer()
    private var waiting: (BurstHeader, CheckedContinuation<Data?, Never>)?
    private(set) var ready = false
    private(set) var stopped = false

    private static func options(_ device: DeviceIdentity, peer: Fingerprint) throws -> NWParameters {
        let options = NWProtocolQUIC.Options(alpn: ["fommi-video/1"])
        options.isDatagram = true
        options.maxDatagramFrameSize = 1200
        try FommiTLS.configure(options.securityProtocolOptions, device: device, pin: peer)
        return NWParameters(quic: options)
    }

    func listen(on link: Link, device: DeviceIdentity, peer: Fingerprint, loopback: Bool) throws {
        guard let port = link.localPort else { throw Problem.noRoute }
        let options = try Self.options(device, peer: peer)
        if loopback { options.requiredInterfaceType = .loopback }
        let listener = try NWListener(using: options, on: port)
        self.listener = listener
        let nonce = UUID()
        listener.stateUpdateHandler = { [weak self, weak link] state in
            Task { @MainActor [weak self] in
                guard let self, !self.stopped else { return }
                switch state {
                case .ready: link?.send(Packet(type: .lane, laneID: nonce))
                case .failed, .waiting: self.close()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] candidate in
            Task { @MainActor [weak self] in
                guard let self, !stopped, connection == nil else { candidate.cancel(); return }
                start(candidate, nonce: nonce, server: true)
            }
        }
        expire()
        listener.start(queue: FommiTLS.io)
    }

    func dial(on link: Link, device: DeviceIdentity, peer: Fingerprint, nonce: UUID) throws {
        guard let endpoint = link.remote else { throw Problem.noRoute }
        let options = try Self.options(device, peer: peer)
        if link.embedded {
            guard let source = link.localPort else { throw Problem.noRoute }
            options.requiredInterfaceType = .loopback
            options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: source)
        }
        expire()
        start(NWConnection(to: endpoint, using: options), nonce: nonce, server: false)
    }

    private func expire() {
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if self?.ready == false { self?.close() }
        }
    }

    private func start(_ candidate: NWConnection, nonce: UUID, server: Bool) {
        connection = candidate
        candidate.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !stopped else { return }
                switch state {
                case .ready:
                    if !server { send(Data(nonce.uuidString.utf8)); ready = true }
                    receive(server ? nonce : nil)
                case .failed, .cancelled: close()
                default: break
                }
            }
        }
        candidate.start(queue: FommiTLS.io)
    }

    private func receive(_ challenge: UUID?) {
        connection?.receiveMessage { [weak self] bytes, _, _, error in
            Task { @MainActor [weak self] in
                guard let self, !stopped else { return }
                guard error == nil, let bytes else { close(); return }
                if let challenge {
                    guard bytes == Data(challenge.uuidString.utf8) else { close(); return }
                    ready = true
                    timeout?.cancel()
                    return
                }
                buffer.insert(bytes)
                if let (header, waiter) = waiting, let frame = buffer.take(header) {
                    waiting = nil
                    waiter.resume(returning: frame)
                }
                receive(nil)
            }
        }
    }

    private func send(_ bytes: Data) {
        connection?.send(content: bytes, completion: .contentProcessed { [weak self] error in
            if error != nil { Task { @MainActor in self?.close() } }
        })
    }

    func transmit(_ bytes: Data) -> BurstHeader? {
        guard ready, !stopped, sequence < .max, (1...BurstHeader.maximum).contains(bytes.count) else { return nil }
        sequence += 1
        let header = BurstHeader(id: sequence, bytes: bytes.count)
        for data in header.fragments(bytes) { send(data) }
        return header
    }

    func read(_ header: BurstHeader) async -> Data? {
        guard !stopped, header.valid, header.id > buffer.consumed,
              header.id - buffer.consumed == 1, waiting == nil else { return nil }
        if let frame = buffer.take(header) { return frame }
        let deadline = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(75)) } catch { return }
            if self?.waiting?.0.id == header.id { self?.close() }
        }
        defer { deadline.cancel() }
        return await withCheckedContinuation { waiting = (header, $0) }
    }

    func close() {
        stopped = true
        ready = false
        timeout?.cancel()
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        waiting?.1.resume(returning: nil)
        waiting = nil
        buffer = BurstBuffer()
    }
}
