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

    // One padded XOR block can repair one missing fragment, including the short tail.
    static let parityIndex = 96

    static func xor(_ source: Data, into block: inout Data) {
        block.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            source.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                for i in 0..<src.count { dst[i] ^= src[i] }
            }
        }
    }

    func fragments(_ data: Data, parity: Bool = false) -> [Data] {
        guard valid, data.count == bytes else { return [] }
        var result = (0..<count).map { index in
            let offset = data.startIndex + index * Self.chunk
            var packet = withUnsafeBytes(of: id.bigEndian) { Data($0) }
            packet.append(UInt8(index))
            packet.append(data[offset..<min(offset + Self.chunk, data.endIndex)])
            return packet
        }
        if parity, count >= 4 {
            var block = Data(count: Self.chunk)
            for packet in result { Self.xor(packet.dropFirst(5), into: &block) }
            var extra = withUnsafeBytes(of: id.bigEndian) { Data($0) }
            extra.append(UInt8(Self.parityIndex))
            extra.append(block)
            result.append(extra)
        }
        return result
    }
}

struct BurstBuffer {
    private var chunks: [UInt32: [Int: Data]] = [:]
    private(set) var consumed: UInt32 = 0

    mutating func insert(_ data: Data) {
        guard (6...(BurstHeader.chunk + 5)).contains(data.count) else { return }
        let id = data.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let index = Int(data[data.startIndex + 4])
        guard id > consumed, id - consumed <= 5, index < BurstHeader.parityIndex ||
              (index == BurstHeader.parityIndex && data.count == BurstHeader.chunk + 5) else { return }
        chunks[id, default: [:]][index] = data.dropFirst(5)
    }

    mutating func discard(through id: UInt32) {
        guard id > consumed else { return }
        chunks = chunks.filter { $0.key > id }
        consumed = id
    }

    mutating func take(_ header: BurstHeader, parity: Bool = false) -> Data? {
        guard header.valid, header.id > consumed, header.id - consumed == 1,
              var set = chunks[header.id], set.count >= header.count else { return nil }
        let extra = set[BurstHeader.parityIndex]
        if let extra, parity, header.count >= 4, set.count == header.count {
            var block = Data(extra)
            var missing: Int?
            for i in 0..<header.count {
                if let part = set[i] {
                    guard part.count == min(BurstHeader.chunk, header.bytes - i * BurstHeader.chunk) else { return nil }
                    BurstHeader.xor(part, into: &block)
                } else if missing == nil { missing = i }
                else { return nil }
            }
            guard let missing else { return nil }
            set[missing] = block.prefix(min(BurstHeader.chunk, header.bytes - missing * BurstHeader.chunk))
        }
        guard set.count == header.count + (extra == nil ? 0 : 1) else { return nil }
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

struct CursorSample: Codable, Sendable {
    let serial: UInt64
    let point: CursorPosition
}

struct BurstWarmup {
    private var remaining = 3

    mutating func cap(_ requested: Int) -> Int {
        guard remaining > 0 else { return requested }
        remaining -= 1
        return min(16, requested)
    }
}

// Session credentials never travel in the clear. Pin the peer already approved on
// this TLS link, then require proof of the one-use nonce delivered over that link.
@MainActor final class VideoLane {
    private var listener: NWListener?
    private var connection: NWConnection?
    private var timeout: Task<Void, Never>?
    private var pacing: Task<Void, Never>?
    private var sequence: UInt32 = 0
    private var warmup = BurstWarmup()
    var enhanced = false
    var onCursor: ((CursorSample) -> Void)?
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
        guard let transport = link.videoTransport, let port = transport.localPort else { throw Problem.noRoute }
        let options = try Self.options(device, peer: peer)
        let bridge: NWEndpoint?
        if link.circuit != nil {
            guard let remote = transport.remote, let local = transport.connection.currentPath?.localEndpoint
            else { throw Problem.noRoute }
            bridge = remote
            options.requiredLocalEndpoint = local
        } else { bridge = nil }
        if loopback { options.requiredInterfaceType = .loopback }
        // A required local endpoint already specifies the listening port.
        let listener = try NWListener(using: options, on: bridge == nil ? port : .any)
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
            if let bridge, candidate.endpoint != bridge { candidate.cancel(); return }
            Task { @MainActor [weak self] in
                guard let self, !stopped, connection == nil else { candidate.cancel(); return }
                start(candidate, nonce: nonce, server: true)
            }
        }
        expire()
        listener.start(queue: FommiTLS.io)
    }

    func dial(on link: Link, device: DeviceIdentity, peer: Fingerprint, nonce: UUID) throws {
        guard let transport = link.videoTransport, let endpoint = transport.remote else { throw Problem.noRoute }
        let options = try Self.options(device, peer: peer)
        if transport.embedded || link.circuit != nil {
            guard let local = transport.connection.currentPath?.localEndpoint else { throw Problem.noRoute }
            if transport.embedded { options.requiredInterfaceType = .loopback }
            options.requiredLocalEndpoint = local
        }
        expire()
        start(NWConnection(to: endpoint, using: options), nonce: nonce, server: false,
              reads: link.circuit == nil ? 1 : 8)
    }

    private func expire() {
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if self?.ready == false { self?.close() }
        }
    }

    private func start(_ candidate: NWConnection, nonce: UUID, server: Bool, reads: Int = 1) {
        connection = candidate
        candidate.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !stopped else { return }
                switch state {
                case .ready:
                    if !server { send(Data(nonce.uuidString.utf8)); ready = true }
                    for _ in 0..<reads { receive(server ? nonce : nil) }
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
                if bytes.starts(with: [0, 0, 0, 0]), bytes.count <= 184, enhanced, let onCursor,
                   let sample = try? JSONDecoder().decode(CursorSample.self, from: bytes.dropFirst(4)),
                   sample.serial > 0, sample.point.valid {
                    onCursor(sample)
                    receive(nil)
                    return
                }
                buffer.insert(bytes)
                if let (header, waiter) = waiting, let frame = buffer.take(header, parity: enhanced) {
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

    func sendCursor(_ sample: CursorSample) -> Bool {
        guard enhanced, ready, !stopped, sample.point.valid,
              let bytes = try? JSONEncoder().encode(sample) else { return false }
        send(Data(count: 4) + bytes) // Video sequence zero is reserved for cursor updates.
        return true
    }

    func transmit(_ bytes: Data, limit: Int? = nil, fragmentLimit: Int? = nil) -> BurstHeader? {
        guard ready, !stopped, pacing == nil, sequence < .max,
              (1...BurstHeader.maximum).contains(bytes.count) else { return nil }
        // Count opportunities, even if the first deltas only fit on TCP.
        let requested = fragmentLimit ?? limit ?? 96
        let cap = limit == nil ? requested : warmup.cap(requested)
        guard bytes.count <= cap * BurstHeader.chunk else { return nil }
        sequence += 1
        let header = BurstHeader(id: sequence, bytes: bytes.count)
        let parts = header.fragments(bytes, parity: fragmentLimit != nil && header.count < cap)
        if limit != nil, parts.count > 4 {
            // Never queue a second burst behind this one. A busy lane uses TLS.
            let batch = cap <= 16 ? 3 : cap <= 32 ? 4 : 6
            // Tighten pacing only for bursts beyond the legacy 32-packet window.
            let interval = Duration.microseconds(parts.count > 32 ? 500 : 1000)
            pacing = Task(priority: .userInitiated) { [weak self] in
                for i in stride(from: 0, to: parts.count, by: batch) {
                    if i > 0 {
                        do { try await Task.sleep(for: interval, tolerance: .microseconds(100)) }
                        catch { return }
                    }
                    guard let self, !stopped else { return }
                    connection?.batch { for part in parts[i...].prefix(batch) { self.send(part) } }
                }
                self?.pacing = nil
            }
        } else {
            connection?.batch { for data in parts { self.send(data) } }
        }
        return header
    }

    func discard(_ header: BurstHeader) {
        buffer.discard(through: header.id)
    }

    func read(_ header: BurstHeader, relayFPS: Int? = nil) async -> Data? {
        guard !stopped, header.valid, header.id > buffer.consumed,
              header.id - buffer.consumed == 1, waiting == nil else { return nil }
        if let frame = buffer.take(header, parity: enhanced) { return frame }
        // On a relay, wait about two frames for reordering before requesting a keyframe.
        let waitMS = relayFPS.map { min(75, max(25, 2_000 / max(1, $0))) } ?? 75
        let deadline = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(waitMS)) } catch { return }
            guard let self, self.waiting?.0.id == header.id else { return }
            self.discard(header)
            let waiter = self.waiting?.1
            self.waiting = nil
            waiter?.resume(returning: nil)
        }
        defer { deadline.cancel() }
        return await withCheckedContinuation { waiting = (header, $0) }
    }

    func close() {
        onCursor = nil
        pacing?.cancel()
        pacing = nil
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
