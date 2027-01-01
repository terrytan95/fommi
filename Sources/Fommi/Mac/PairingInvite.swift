import CoreImage.CIFilterBuiltins
import CryptoKit
import Network
import SwiftUI
import SystemConfiguration

@MainActor @Observable
final class PairingInvite {
    static func sameTicket(_ received: Data?, _ expected: Data) -> Bool {
        guard let received, received.count == 32, expected.count == 32 else { return false }
        return SymmetricKey(data: received) == SymmetricKey(data: expected)
    }

    private(set) var code: PairingCode?
    private(set) var issue: Problem?
    private(set) var redeemed = false
    private(set) var cableFingerprint: Fingerprint?
    private var cable: Link?
    private var publication: (exchange: any InvitationExchange, id: String)?
    private var listener: Listener?
    private var candidates: [UUID: Link] = [:]
    private var expiry: Task<Void, Never>?
    private var generation = UUID()
    var port: UInt16? { listener?.port }

    static func addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var next = first
        while let entry = next?.pointee {
            next = entry.ifa_next
            guard entry.ifa_flags & UInt32(IFF_UP) != 0, let addr = entry.ifa_addr,
                  [AF_INET, AF_INET6].contains(Int32(addr.pointee.sa_family)) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let host = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if PairingCode.local(host), !result.contains(host) { result.append(host) }
        }
        return Array((result.filter { !$0.contains(":") } + result.filter { $0.contains(":") }).prefix(4))
    }

    static var computerName: String {
        let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
        let valid = name.utf8.count <= 96 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.rangeOfCharacter(from: .controlCharacters) == nil
        return valid ? name : "Mac"
    }

    static func image(_ code: PairingCode) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(try code.text().utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { throw Problem.rendering }
        return image
    }

    func start(model: Workspace, addresses: [String], loopbackOnly: Bool = false,
               account: (any InvitationExchange)? = nil) async {
        guard !model.demo, !model.storageError, !model.needsQuitConfirmation, model.incoming == nil, listener == nil, cable == nil else {
            issue = .busy
            return
        }
        let request = UUID()
        generation = request
        redeemed = false
        issue = nil
        do {
            if let account, !account.supported { throw Problem.accountUnavailable }
            guard !addresses.isEmpty else { throw Problem.noLocalAddress }
            let identity = try await model.localIdentity()
            guard generation == request, !Task.isCancelled, model.incoming == nil,
                  !model.needsQuitConfirmation else { return }
            let fingerprint = try identity.credentials().fingerprint
            let invitation = try PairingCode(name: Self.computerName, kind: .desktop,
                                             addresses: addresses, host: fingerprint)
            let server = try Listener(device: identity, loopbackOnly: loopbackOnly, port: loopbackOnly ? nil : PairingCode.port)
            listener = server
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(PairingCode.lifetime)) } catch { return }
                self?.stop()
                self?.issue = account == nil ? .invalidCode : .timeout
            }
            server.start { [weak self] error in
                guard let self else { return }
                if let error { stop(); issue = error; return }
                code = invitation
                if let account { publish(invitation, to: account, request: request) }
            } accept: { [weak self] connection in
                // TLS teardown can lag a rescan. Bound handshakes, then consume exactly one ticket.
                guard let self, candidates.count < 3, code != nil else { connection.cancel(); return }
                receive(Link(connection), model: model)
            }
        } catch {
            guard generation == request else { return }
            stop()
            issue = error as? Problem ?? .cannotListen
        }
    }

    private func publish(_ invitation: PairingCode, to account: any InvitationExchange, request: UUID) {
        Task {
            do {
                let id = try await account.publish(invitation)
                guard generation == request, Self.sameTicket(code?.ticket, invitation.ticket) else {
                    try await account.withdraw(id)
                    return
                }
                publication = (account, id)
            } catch {
                guard generation == request else { return }
                stop()
                issue = error as? Problem ?? .secureStore
            }
        }
    }

    private func withdraw() {
        guard let publication else { return }
        self.publication = nil
        // Expiry and listener shutdown invalidate the invitation even if sync is offline.
        Task { try? await publication.exchange.withdraw(publication.id) }
    }

    private func receive(_ link: Link, model: Workspace) {
        let id = UUID()
        candidates[id] = link
        link.onClose = { [weak self] _ in self?.candidates[id] = nil }
        Task { [weak self] in
            do {
                let peer = try await link.start()
                link.arm(for: .seconds(5))
                let request = try await link.read()
                guard let self, self.candidates[id] === link, let code, peer.bytes != code.fingerprint,
                      request.type == .pair, Self.sameTicket(request.ticket, code.ticket) else { throw Problem.refused }
                try code.validate(at: .now)
                // Consume before sending. The pairing socket can never accept a frame or input request.
                listener?.stop()
                listener = nil
                self.code = nil
                withdraw()
                for other in candidates.values where other !== link { other.close(.refused) }
                expiry?.cancel()
                model.library.pairedMobile = true
                redeemed = true
                link.send(Packet(type: .paired), thenClose: true)
            } catch { link.close(.refused) }
        }
    }

    // A pre-upgrade Mac has no first-pair evidence. Fall back to an explicit Mac confirmation.
    static func automaticUSB(paired: Bool?, uptime: TimeInterval?) -> Bool {
        paired == false || uptime.map { (0..<600).contains($0) } == true
    }

    static var uptime: TimeInterval? {
        var boot = timeval()
        var size = MemoryLayout.size(ofValue: boot)
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Date.now.timeIntervalSince1970 - Double(boot.tv_sec) - Double(boot.tv_usec) / 1e6
    }

    func startCable(model: Workspace, confirmed: Bool, addresses: [String],
                    open: @MainActor (DeviceIdentity) throws -> Link = USBMux.open) async {
        guard !model.demo, !model.storageError, !model.needsQuitConfirmation, model.incoming == nil,
              listener == nil, cable == nil else { issue = .busy; return }
        let request = UUID()
        generation = request
        issue = nil
        redeemed = false
        do {
            var routes = addresses
            if let local = HostName.local?.lowercased(), CableOffer(name: "Mac", addresses: [local]).valid,
               !routes.contains(local) {
                routes = Array(routes.prefix(3)) + [local]
            }
            let offer = CableOffer(name: Self.computerName, addresses: routes)
            guard offer.valid else { throw Problem.noLocalAddress }
            let device = try await model.localIdentity()
            guard request == generation, !Task.isCancelled else { return }
            let local = try device.credentials().fingerprint
            let end = ContinuousClock.now + .seconds(PairingCode.lifetime)
            while ContinuousClock.now < end {
                guard confirmed || Self.automaticUSB(paired: model.library.pairedMobile, uptime: Self.uptime)
                else { throw Problem.timeout }
                let channel = try open(device)
                cable = channel
                let peer: Fingerprint
                do { peer = try await channel.start() }
                catch {
                    guard request == generation, !Task.isCancelled else { return }
                    channel.close()
                    cable = nil
                    try await Task.sleep(for: .seconds(2))
                    guard request == generation else { return }
                    continue
                }
                guard request == generation, !Task.isCancelled, peer != local else { throw Problem.identity }
                cableFingerprint = local
                channel.arm(for: min(.seconds(90), ContinuousClock.now.duration(to: end)))
                channel.send(Packet(type: .cableOffer, cable: offer))
                let response = try await channel.read()
                guard request == generation, !Task.isCancelled, ContinuousClock.now < end,
                      confirmed || Self.automaticUSB(paired: model.library.pairedMobile, uptime: Self.uptime),
                      !model.needsQuitConfirmation, model.incoming == nil,
                      response.type == .pair, response.ticket == local.bytes else { throw Problem.refused }
                cableFingerprint = nil
                model.library.pairedMobile = true
                redeemed = true
                channel.send(Packet(type: .paired), thenClose: true)
                return
            }
            throw Problem.timeout
        } catch {
            guard request == generation else { return }
            stop()
            issue = error as? Problem ?? .unreachable
        }
    }

    func stop() {
        generation = UUID()
        issue = nil
        redeemed = false
        cable?.close()
        cable = nil
        cableFingerprint = nil
        listener?.stop()
        listener = nil
        code = nil
        withdraw()
        expiry?.cancel()
        expiry = nil
        for link in candidates.values { link.close() }
        candidates.removeAll()
    }
}
