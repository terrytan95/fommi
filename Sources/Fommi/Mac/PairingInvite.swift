import CoreImage.CIFilterBuiltins
import Network
import SwiftUI
import SystemConfiguration

@MainActor @Observable
final class PairingInvite {
    private(set) var code: PairingCode?
    private(set) var issue: Problem?
    private(set) var redeemed = false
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

    static func image(_ code: PairingCode) throws -> CGImage {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(try code.text().utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { throw Problem.rendering }
        return image
    }

    func start(model: Workspace, addresses: [String], loopbackOnly: Bool = false) async {
        guard !model.demo, !model.needsQuitConfirmation, model.incoming == nil, listener == nil else {
            issue = .busy
            return
        }
        let request = UUID()
        generation = request
        redeemed = false
        issue = nil
        do {
            guard !addresses.isEmpty else { throw Problem.noLocalAddress }
            let identity = try await model.pairingStore.identity()
            guard generation == request, !Task.isCancelled, model.incoming == nil,
                  !model.needsQuitConfirmation else { return }
            let fingerprint = try identity.credentials().fingerprint
            let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
            let validName = name.utf8.count <= 96 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && name.rangeOfCharacter(from: .controlCharacters) == nil
            let invitation = try PairingCode(name: validName ? name : "Mac", kind: .desktop,
                                             addresses: addresses, host: fingerprint)
            let server = try Listener(device: identity, loopbackOnly: loopbackOnly, port: PairingCode.port)
            listener = server
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(PairingCode.lifetime)) } catch { return }
                self?.stop()
                self?.issue = .invalidCode
            }
            server.start { [weak self] error in
                guard let self else { return }
                if let error { stop(); issue = error }
                else { code = invitation }
            } accept: { [weak self] connection in
                // TLS teardown can lag a rescan. Bound handshakes, then consume exactly one ticket.
                guard let self, candidates.count < 3, code != nil else { connection.cancel(); return }
                receive(Link(connection))
            }
        } catch {
            guard generation == request else { return }
            stop()
            issue = error as? Problem ?? .cannotListen
        }
    }

    private func receive(_ link: Link) {
        let id = UUID()
        candidates[id] = link
        link.onClose = { [weak self] _ in self?.candidates[id] = nil }
        Task { [weak self] in
            do {
                let peer = try await link.start()
                link.arm(for: .seconds(5))
                let request = try await link.read()
                guard let self, self.candidates[id] === link, let code, peer.bytes != code.fingerprint,
                      request.type == .pair, request.ticket == code.ticket else { throw Problem.refused }
                try code.validate(at: .now)
                // Consume before sending. The pairing socket can never accept a frame or input request.
                listener?.stop()
                listener = nil
                self.code = nil
                for other in candidates.values where other !== link { other.close(.refused) }
                expiry?.cancel()
                redeemed = true
                link.send(Packet(type: .paired), thenClose: true)
            } catch { link.close(.refused) }
        }
    }

    func stop() {
        generation = UUID()
        issue = nil
        redeemed = false
        listener?.stop()
        listener = nil
        code = nil
        expiry?.cancel()
        expiry = nil
        for link in candidates.values { link.close() }
        candidates.removeAll()
    }
}

struct PairingInviteView: View {
    let model: Workspace
    private var invite: PairingInvite { model.invitation }

    var body: some View {
        VStack(spacing: 16) {
            Text(L("Pair a mobile device")).font(.title2.bold())
            if let issue = invite.issue {
                Text(issue == .cannotListen ? L("Couldn’t open pairing on TCP port 49272. Check local network access.") : issue.message)
            } else if invite.redeemed {
                Label(L("Code used. Check the mobile device."), systemImage: "checkmark.circle")
            } else if let code = invite.code {
                if let image = try? PairingInvite.image(code) {
                    Text(L("In Fommi on iPhone or iPad, tap Scan QR code."))
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                        .frame(width: 280, height: 280).padding(20).background(.white, in: .rect(cornerRadius: 16))
                    Text(L("Single use • Expires in two minutes • No screen access"))
                        .font(.callout).foregroundStyle(.secondary)
                } else { Text(L("Couldn’t display the pairing code. Close and try again.")) }
            } else {
                ProgressView()
            }
            Button(L("Done")) { model.panel = nil }.keyboardShortcut(.cancelAction)
        }
        .multilineTextAlignment(.center)
        .task { await invite.start(model: model, addresses: PairingInvite.addresses()) }
        .onChange(of: model.incoming?.id) { _, id in if id != nil { model.panel = nil } }
        .onDisappear { invite.stop() }
    }
}
