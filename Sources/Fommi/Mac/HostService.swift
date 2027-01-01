import Foundation
import Network

@MainActor
protocol HostDesktop: AnyObject {
    var screenAllowed: Bool { get }
    var supportsTrust: Bool { get }
    var inputAllowed: Bool { get }
    var choices: PictureCapabilities { get }
    func tune(_ percent: Int?, quality: StreamQuality?)
    func restartVideo()
    var cursorPosition: CursorPosition? { get }
    func begin()
    func updateControls(_ options: DesktopOptions) -> Bool?
    func capture(_ settings: Picture, video: Packet.Video?) async throws -> EncodedFrame
    func startAudio() throws -> AsyncStream<Data>
    func stopAudio()
    func inject(_ event: RemoteInput)
    func writeClipboard(_ text: String) -> Bool
    func readClipboard() -> Data?
    func release()
    func finish()
}

extension HostDesktop {
    func tune(_ percent: Int?, quality: StreamQuality?) {}
    func restartVideo() {}
    var cursorPosition: CursorPosition? { nil }
}

extension Workspace {
    var accountListenerBinding: String? {
        sharedDisplay?.isMain == true && host.permissions[.screen] == .available ? accountBinding : nil
    }

    func updateAccountSharing() {
        guard accountListenerBinding != nil else {
            service?.stopAccountAccess()
            return
        }
        guard !host.listening, !startingHost, sharingInterruption == nil else { return }
        allowConnections(true, accountOnly: true)
    }

    func allowConnections(_ enabled: Bool, accountOnly: Bool = false) {
        if demo { host.accepting = enabled; return }
        if !enabled {
            service?.stopListening(keepAccount: true)
            return
        }
        recheck()
        guard library.roles.host, host.permissions[.screen] == .available else {
            hostIssue = .capture
            return
        }
        refreshDisplays()
        guard let sharedDisplay, sharedDisplay.isCurrent else { return }
        if service == nil { service = HostService(model: self, desktop: MacDesktop(display: sharedDisplay)) }
        service?.start(accountOnly: accountOnly)
    }

    @discardableResult
    func refreshTrust() -> Bool {
        guard !demo else { return false }
        do {
            trustedDevices = try trustStore.readTrust()
            if trustReadFailed && hostIssue == .secureStore { hostIssue = nil }
            trustReadFailed = false
            return true
        } catch {
            trustedDevices = []
            trustReadFailed = true
            hostIssue = .secureStore
            return false
        }
    }

    fileprivate func trusted(host: Fingerprint, controller: Fingerprint) -> TrustedDevice? {
        trustedDevices.first { $0.host == host && $0.controller == controller }
    }

    fileprivate func grantTrust(_ device: TrustedDevice) -> Bool {
        guard refreshTrust() else { return false }
        var next = trustedDevices.filter { $0.controller != device.controller }
        next.append(device)
        return saveTrust(next)
    }

    fileprivate func fillMissingName(_ name: String, host: Fingerprint, controller: Fingerprint) {
        // Never create or renew a grant when backfilling legacy display metadata.
        guard PairDigits.validName(name), let index = trustedDevices.firstIndex(where: {
            $0.host == host && $0.controller == controller && $0.name == nil
        }) else { return }
        var updated = trustedDevices
        updated[index].name = name
        _ = saveTrust(updated)
    }

    private func saveTrust(_ next: [TrustedDevice]) -> Bool {
        do {
            try trustStore.writeTrust(next)
            trustedDevices = next
            if hostIssue == .secureStore { hostIssue = nil }
            return true
        } catch {
            hostIssue = .secureStore
            return false
        }
    }

    @discardableResult
    func revokeTrust(_ device: TrustedDevice?) -> Bool {
        guard !demo else { return false }
        service?.cancelPendingTrust(device)
        if let device { service?.disconnectTrusted(device) }
        guard refreshTrust() else {
            if device == nil { service?.shutdown() }
            else { service?.stopListening() }
            return false
        }
        let remaining: [TrustedDevice]
        if let device {
            remaining = trustedDevices.filter { !device.matches($0) }
        } else {
            for saved in trustedDevices { service?.disconnectTrusted(saved) }
            remaining = []
        }
        // The affected session is already closed. Block new admissions if the grant is still on disk.
        guard saveTrust(remaining) else { service?.stopListening(); return false }
        return true
    }

    func guest(for device: TrustedDevice) -> Host.Guest? {
        guard let guest = host.guests.first, service?.currentController?.matches(device) == true else { return nil }
        return guest
    }

    func stopGuest(_ id: UUID) {
        if demo { host.stop(id) }
        else { service?.stopGuest(id) }
    }

    func stopSharing() {
        service?.shutdown()
        host.sharesClipboard = false
        host.guests.removeAll()
        host.accepting = false
    }
}

// One locally approved guest at a time. Closing the listener leaves a granted session intact.
@MainActor
final class HostService {
    private weak var model: Workspace?
    private let desktop: any HostDesktop
    private let loopbackOnly: Bool
    private let ownsConnection: @MainActor (Link, String) async -> Bool
    private var accountSession = false
    private var startingAccountOnly = false
    // Account-only mode uses one listener per verified local tailnet address.
    private var listeners: [Listener] = []
    private var releasingPort: Task<Void, Never>?
    private var listener: Listener? { listeners.first }
    private var startID: UUID?
    private var candidates: [ObjectIdentifier: Link] = [:] {
        didSet { updateConnectionActivity() }
    }
    private var forwarding: Link?
    private var receiving: Link?
    private var relayPeer: TrustedDevice?
    private var pendingDestination: Link?
    private let relayTestPort: UInt16?
    private var stream: Link? {
        didSet { updateConnectionActivity() }
    }

    // Cover TLS admission and the interval before a request or guest appears in the UI.
    private func updateConnectionActivity() {
        guard let model, model.service === self else { return }
        model.hostConnectionBusy = !candidates.isEmpty || stream != nil
    }

    private var guest: Host.Guest?
    fileprivate private(set) var currentController: TrustedDevice?
    private var pendingTrust: TrustedDevice?
    private var work: Task<Void, Never>?
    private var capture: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?
    private var queuedPulls: [Packet] = []
    private(set) var lane: VideoLane?
    private var cursorTask: Task<Void, Never>?
    private var video: Packet.Video?
    private var lastCapture: ContinuousClock.Instant?
    private var missingFrame = false
    private var sentFrame = false
    private var inputCount = 0
    private var inputWindow = ContinuousClock.now

    init(model: Workspace, desktop: any HostDesktop, loopbackOnly: Bool = false, relayTestPort: UInt16? = nil,
         ownsConnection: @escaping @MainActor (Link, String) async -> Bool = TailnetClient.owns) {
        self.ownsConnection = ownsConnection
        self.relayTestPort = loopbackOnly ? relayTestPort : nil
        self.model = model
        self.desktop = desktop
        self.loopbackOnly = loopbackOnly
    }

    var port: UInt16? { listener?.port }

    func setKeepAwake(_ enabled: Bool, acquire: @MainActor () -> (() -> Void)? = SharingPower.preventIdleSleep) {
        guard let model, !model.demo else { return }
        guard enabled else { model.sharingPower.stop(); return }
        permissionChanged()
        guard model.host.listening, port != nil else { return }
        model.sharingPower.start(for: self, acquire: acquire)
    }

    private func withdrawListeners() {
        guard !listeners.isEmpty else { return }
        let previous = listeners
        listeners = []
        for old in previous { old.stop() }
        // A rapid stop/start must also wait for cancellations from an earlier transition.
        releasingPort = Task { [releasingPort] in
            await releasingPort?.value
            for old in previous { await old.waitForStop() }
        }
    }

    func start(accountOnly: Bool = false) {
        guard let model, !model.demo, model.library.roles.host, desktop.screenAllowed,
              !model.host.accepting, !model.startingHost else { return }
        let binding = model.accountListenerBinding
        if accountOnly && (binding == nil || !desktop.supportsTrust || model.sharingInterruption != nil) { return }
        if model.host.accountOnly && (loopbackOnly || accountOnly) {
            if !accountOnly {
                guard checkSharing(model) else { return }
                model.hostIssue = nil
                model.host.accepting = true
                model.host.accountOnly = false
            }
            return
        }
        // Withdraw the old scope before looking up addresses. Never fall back to a wildcard.
        withdrawListeners()
        model.host.accountOnly = false
        let id = UUID()
        startID = id
        startingAccountOnly = accountOnly
        model.sharingInterruption = nil
        model.hostIssue = nil
        model.startingHost = true
        Task { [weak self, releasingPort] in
            do {
                await releasingPort?.value
                guard let self, startID == id else { return }
                let addresses: [String?]
                if accountOnly && !loopbackOnly {
                    addresses = try await TailnetClient.localAddresses(TailnetClient.directory(), binding: binding)
                } else {
                    addresses = [nil]
                }
                guard startID == id else { return }
                let identity = try await model.localIdentity()
                guard startID == id else { return }
                guard checkSharing(model) else { return }
                let local = try identity.credentials().fingerprint
                listeners = try addresses.map { try Listener(device: identity, loopbackOnly: loopbackOnly, localAddress: $0) }
                for current in listeners {
                    current.start { [weak self] error in
                        guard let self, startID == id else { return }
                        if let error {
                            stopListening()
                            model.hostIssue = error
                            return
                        }
                        guard listeners.allSatisfy({ $0.port != nil }) else { return }
                        guard checkSharing(model) else { return }
                        guard !accountOnly || (binding == model.accountListenerBinding && desktop.supportsTrust &&
                            model.sharingInterruption == nil) else { stopListening(); return }
                        startingAccountOnly = false
                        model.startingHost = false
                        model.host.accountOnly = accountOnly
                        model.host.accepting = !accountOnly
                    } accept: { [weak self] connection in
                        guard let self, startID == id, model.host.listening, stream == nil,
                              Self.admits(connection.endpoint, pending: candidates.values.map { $0.connection.endpoint }) else {
                            connection.cancel()
                            return
                        }
                        accept(connection, local: local)
                    }
                }
            } catch {
                guard self?.startID == id else { return }
                self?.stopListening()
                model.hostIssue = error as? Problem ?? .cannotListen
            }
        }
    }

    private var canShowCode: Bool {
        guard let model else { return false }
        return !model.demo && model.panel == .controlCode && model.windowPresented && model.host.accepting
            && !model.storageError && model.library.roles.host && !model.needsQuitConfirmation && stream == nil
            && desktop.screenAllowed && desktop.inputAllowed && listener?.port != nil
            && forwarding == nil && receiving == nil
    }

    func openCode() {
        guard canShowCode, model?.controlCode == nil else { return }
        model?.codeExhausted = false
        model?.controlCode = ControlCode(now: .now)
        let name = PairingInvite.computerName
        if !loopbackOnly { listener?.advertiseCode(as: name.utf8.count <= 63 ? name : "Fommi Mac") }
    }

    func refreshCode(at now: ContinuousClock.Instant) {
        guard model?.controlCode != nil else { return }
        if !canShowCode || model?.controlCode?.rotate(at: now) != true {
            model?.codeExhausted = model?.controlCode?.exhausted == true
            closeCode()
        }
    }

    func closeCode() {
        guard model?.controlCode != nil else { return }
        model?.controlCode = nil
        if !loopbackOnly { listener?.advertiseCode(as: nil) }
    }

    func stopAccountAccess() {
        if accountSession { end(.end) }
        if startingAccountOnly || model?.host.accountOnly == true { stopListening() }
    }

    func stopListening(keepAccount: Bool = false) {
        // The test loopback listener is already restricted to the local machine.
        let keep = keepAccount && model?.host.listening == true && model?.accountListenerBinding != nil &&
            model?.sharingInterruption == nil && desktop.screenAllowed && desktop.supportsTrust && port != nil
        stopRelay()
        model?.relayEnabled = false
        model?.acceptRelayed = false
        closeCode()
        startingAccountOnly = false
        if !keep {
            model?.sharingPower.stop()
            startID = nil
            missingFrame = false
            withdrawListeners()
        }
        let pending = candidates.values
        candidates.removeAll()
        for channel in pending { channel.close() }
        model?.startingHost = false
        model?.host.accepting = false
        model?.host.accountOnly = keep && loopbackOnly
        if guest == nil {
            model?.host.sharesClipboard = false
            end(.denied)
        }
        if keep && !loopbackOnly {
            start(accountOnly: true)
            // A second permission check can fail before start takes ownership.
            if !listeners.isEmpty { stopListening() }
        }
    }

    static func admits(_ endpoint: NWEndpoint, pending: [NWEndpoint]) -> Bool {
        guard pending.count < 3, let address = Link.address(endpoint) else { return false }
        return pending.filter { Link.address($0) == address }.count < 2
    }

    private func accept(_ connection: NWConnection, local: Fingerprint) {
        guard let model, model.library.roles.host, desktop.screenAllowed else {
            connection.cancel()
            stopListening()
            return
        }
        let channel = Link(connection)
        let id = ObjectIdentifier(channel)
        candidates[id] = channel
        channel.onClose = { [weak self] _ in self?.candidates[id] = nil }
        Task { [weak self] in
            do {
                let peer = try await channel.start()
                guard peer != local else { throw Problem.sameDevice }
                let first = try await channel.read()
                guard let self, candidates[id] === channel, stream == nil, model.host.listening,
                      model.library.roles.host, desktop.screenAllowed else { throw Problem.busy }
                let byCode = first.type == .codeStart
                if byCode && !model.host.accepting { throw Problem.refused }
                var account: String?
                let verify = (first.type == .hello && first.trust == true) ||
                    (first.type == .availability && model.host.accountOnly)
                if verify,
                   desktop.supportsTrust, let binding = model.accountListenerBinding,
                   await ownsConnection(channel, binding), model.accountListenerBinding == binding {
                    account = binding
                }
                guard candidates[id] === channel, channel.closed == nil, stream == nil,
                      model.host.listening, model.library.roles.host, desktop.screenAllowed,
                      model.host.accepting || account != nil else { throw Problem.refused }
                if first.type == .relayOpen || first.type == .relayDeliver {
                    try await self.relay(first, from: channel, peer: peer, local: local, model: model)
                    return
                }
                guard forwarding == nil, receiving == nil else { throw Problem.busy }
                if first.type == .availability {
                    // No approval, capture, input or device data in this single-use exchange.
                    channel.arm(for: .seconds(2))
                    channel.send(Packet(type: .availabilityReply, control: desktop.inputAllowed), thenClose: true)
                    return
                }
                var deviceName: String?
                if byCode {
                    do {
                        guard canShowCode, first.trust != true || desktop.supportsTrust,
                              let lease = model.controlCode?.reserve(at: .now) else { throw Problem.invalidCode }
                        defer {
                            model.controlCode?.release(lease)
                            refreshCode(at: .now)
                        }
                        deviceName = try await verifyCode(first, on: channel, peers: Comparison(host: local, controller: peer), lease: lease)
                        guard candidates[id] === channel, channel.closed == nil, canShowCode,
                              model.controlCode?.current(lease, at: .now) == true else { throw Problem.invalidCode }
                        // Consume before making the channel the active stream, with no suspension in between.
                        closeCode()
                    } catch {
                        channel.send(Packet(type: .denied), thenClose: true)
                        return
                    }
                    model.panel = nil
                } else {
                    guard first.type == .hello else { throw Problem.incompatible }
                    deviceName = first.requestName
                    if model.controlCode != nil {
                        channel.send(Packet(type: .busy), thenClose: true)
                        return
                    }
                }
                candidates[id] = nil
                video = first.video.map { VideoEncoder.preferred(for: $0) }
                beginRequest(channel, local: local, peer: peer, model: model, byCode: byCode,
                             trust: first.trust == true, deviceName: deviceName, commitment: first.requestCommitment,
                             account: account)
            } catch { channel.close() }
        }
    }

    func stopRelay() {
        forwarding?.close(.ended)
        guard receiving != nil else { return }
        if stream != nil { end(.end) }
        else { receiving?.close(.ended) }
    }

    private func relay(_ request: Packet, from channel: Link, peer: Fingerprint,
                       local: Fingerprint, model: Workspace) async throws {
        guard forwarding == nil, receiving == nil, model.controlCode == nil,
              !model.storageError, !model.demo, let requested = request.ticket,
              requested != peer.bytes, requested != local.bytes,
              model.refreshTrust(), let relayGrant = model.trusted(host: local, controller: peer)
        else { throw Problem.refused }
        let id = ObjectIdentifier(channel)
        let delivery = request.type == .relayDeliver
        if delivery {
            guard model.acceptRelayed else { throw Problem.refused }
            receiving = channel
        } else {
            guard model.relayEnabled, model.library.roles.controller, model.deletingDevice == nil,
                  model.relayTargets.values.contains(where: { $0.bytes == requested })
            else { throw Problem.refused }
            forwarding = channel
        }
        relayPeer = relayGrant
        channel.onClose = { [weak self] _ in
            guard let self else { return }
            candidates[id] = nil
            pendingDestination?.close()
            pendingDestination = nil
            relayPeer = nil
            if delivery { receiving = nil } else { forwarding = nil }
            self.model?.relayActivity = nil
        }
        func valid() -> Bool {
            candidates[id] === channel && channel.closed == nil && stream == nil && model.host.accepting
                && model.library.roles.host && desktop.screenAllowed && model.controlCode == nil
                && !model.storageError && model.refreshTrust()
                && model.trusted(host: local, controller: peer) != nil
        }
        let identity = try await model.localIdentity()
        guard valid(), try identity.credentials().fingerprint == local else { throw Problem.refused }
        if delivery {
            guard model.acceptRelayed else { throw Problem.refused }
            channel.send(Packet(type: .relayReady, relayVideo: request.relayVideo))
            let circuit = SessionCircuit(channel, video: request.relayVideo == true)
            let (inner, controller) = try await circuit.open(device: identity, server: true)
            guard controller.bytes == requested, valid(), model.acceptRelayed else { throw Problem.changedPeer }
            let hello = try await inner.read()
            guard hello.type == .hello, valid(), model.acceptRelayed else { throw Problem.refused }
            candidates[id] = nil
            model.relayActivity = L("Receiving via a trusted bridge")
            video = hello.video.map { VideoEncoder.preferred(for: $0) }
            beginRequest(inner, local: local, peer: controller, model: model, byCode: false,
                         trust: hello.trust == true, deviceName: hello.requestName, commitment: hello.requestCommitment)
            return
        }
        // Resolve only a local allowlist entry. The request carries no IP, hostname or port.
        let pins = try await model.pairingStore.pins()
        guard valid(), let match = model.relayTargets.first(where: { $0.value.bytes == requested }),
              pins[match.key] == match.value, let target = model.library.computer(match.key),
              let address = relayTestPort == nil ? target.relayLANAddress : "127.0.0.1"
        else { throw Problem.refused }
        guard !loopbackOnly || relayTestPort != nil else { throw Problem.refused }
        let onward = try Link(address: address, port: relayTestPort ?? Packet.port, device: identity)
        pendingDestination = onward
        var joined = false
        defer { if !joined { onward.close() } }
        guard try await onward.start() == match.value, valid(), model.relayTargets[match.key] == match.value
        else { throw Problem.changedPeer }
        channel.arm(for: .seconds(75))
        onward.arm(for: .seconds(65))
        onward.send(Packet(type: .relayDeliver, ticket: peer.bytes, relayVideo: request.relayVideo))
        let reply = try await onward.read()
        guard reply.type == .relayReady, valid(), onward.closed == nil,
              model.library.roles.controller, model.relayTargets[match.key] == match.value,
              model.library.computer(match.key)?.addresses == target.addresses else { throw Problem.refused }
        model.relayActivity = target.displayName
        pendingDestination = nil
        let circuit = SessionCircuit(channel)
        let video = request.relayVideo == true && reply.relayVideo == true && circuit.startMedia(to: onward)
        channel.send(Packet(type: .relayReady, relayVideo: video ? true : nil))
        circuit.join(onward)
        joined = true
    }


    private func verifyCode(_ first: Packet, on channel: Link, peers: Comparison, lease: UUID) async throws -> String? {
        guard let model, let start = first.ticket, let digits = model.controlCode?.digits else {
            throw Problem.invalidCode
        }
        let exchange = CodeExchange()
        let reply = try await exchange.begin(digits, peers: peers, replyingTo: start)
        guard canShowCode, model.controlCode?.current(lease, at: .now) == true else { throw Problem.invalidCode }
        channel.send(Packet(type: .codeReply, ticket: reply, trust: first.trust, acceptsDeviceName: first.trust))
        let response = try await channel.read()
        guard response.type == .codeProof, let proof = response.ticket,
              response.deviceName == nil || first.trust == true,
              try await exchange.finish(proof).isEmpty else { throw Problem.invalidCode }
        return response.deviceName
    }

    private func beginRequest(_ channel: Link, local: Fingerprint, peer: Fingerprint, model: Workspace,
                              byCode: Bool, trust: Bool, deviceName: String?, commitment: Data?, account: String? = nil) {
        stream = channel
        currentController = TrustedDevice(host: local, controller: peer)
        channel.onClose = { [weak self, weak channel] _ in
            guard let self, self.stream === channel else { return }
            self.end(nil)
        }
        work = Task { [weak self] in
            guard let self else { return }
            do {
                guard stream === channel, model.host.listening else { return }
                let returning = model.host.accepting && !byCode && trust && desktop.supportsTrust &&
                    !model.storageError && desktop.inputAllowed && model.refreshTrust() &&
                    model.trusted(host: local, controller: peer) != nil
                let ownDevice = !returning && !byCode && trust && account != nil &&
                    account == model.accountListenerBinding && desktop.supportsTrust
                guard ownDevice || model.host.accepting else { throw Problem.refused }
                let immediate = ownDevice || returning || (byCode && !trust)
                var offer = Packet.offer(desktop.choices)
                offer.systemAudio = true
                offer.acceptsFiles = true
                if model.clipboardEnabled { offer.acceptsClipboard = true }
                if model.host.sharesClipboard { offer.sharesClipboard = true }
                var lastClipboard: ContinuousClock.Instant?
                var lastRead: ContinuousClock.Instant?
                var check: RequestCheck?
                if !immediate, !byCode, let deviceName {
                    check = try RequestCheck(channel.connection, name: deviceName)
                    offer.requestChallenge = check?.nonce
                }
                channel.arm(for: .seconds(immediate || check != nil ? 5 : 60))
                if returning || ownDevice { offer.trust = true }
                offer.video = video
                if video != nil { offer.adaptive = true; offer.datagrams = channel.videoTransport != nil ? true : nil; offer.refinement = true }
                if offer.datagrams == true {
                    if channel.circuit != nil { offer.burstLimit = 32 }
                    offer.fragmentLimit = channel.circuit == nil ? 96 : 48
                }
                channel.send(offer)
                if immediate {
                    accountSession = ownDevice
                    admit(peer, allowControl: ownDevice ? desktop.inputAllowed : true, name: deviceName)
                    if returning, guest != nil, let deviceName {
                        model.fillMissingName(deviceName, host: local, controller: peer)
                    }
                } else {
                    var request = Comparison(host: local, controller: peer, requestingTrust: byCode, deviceName: deviceName)
                    if let check {
                        let reveal = try await channel.read()
                        guard stream === channel, channel.closed == nil, model.host.accepting,
                              model.library.roles.host, desktop.screenAllowed,
                              reveal.type == .requestReveal, let nonce = reveal.requestNonce,
                              check.commitment(nonce) == commitment else { throw Problem.identity }
                        request.requestNumber = check.number(controller: nonce, host: check.nonce)
                        channel.arm(for: .seconds(60))
                    }
                    model.incoming = request
                    if byCode { model.panel = .incoming }
                }
                while stream === channel {
                    let packet = try await channel.read()
                    guard stream === channel else { return }
                    if packet.type == .end { end(nil); return }
                    guard let guest else { throw Problem.refused }
                    // Evaluate only for interaction packets, never for each media pull.
                    var interaction: Interaction {
                        Interaction(canControl: guest.canControl, sentFrame: sentFrame, validScope: validScope(),
                                    reviewingFiles: model.reviewingFiles, pendingAudio: audioRequest?.allowed == false)
                    }
                    switch packet.type {
                    case .audioRequest:
                        guard sentFrame, validScope(), withinBudget(), let id = packet.audioID,
                              audioRequest == nil else { throw Problem.refused }
                        // Remote input must never be able to press the local approval button.
                        desktop.release()
                        audioRequest = .init(stream: id)
                    case .audioStop:
                        guard sentFrame, withinBudget() else { throw Problem.refused }
                        if audioRequest?.stream == packet.audioID { stopAudio() }
                    case .probe:
                        guard sentFrame, video != nil, withinBudget() else { throw Problem.incompatible }
                        channel.send(Packet(type: .probe, probe: packet.probe))
                    case .pull:
                        if let limit = packet.burstLimit, limit > (offer.burstLimit ?? 0) { throw Problem.incompatible }
                        if let cap = packet.fragmentLimit {
                            guard cap <= (offer.fragmentLimit ?? 0),
                                  (packet.burstLimit != nil) == (channel.circuit != nil) else { throw Problem.incompatible }
                        }
                        guard packet.picture != nil else { throw Problem.incompatible }
                        if let limit = packet.video {
                            guard video?.supports(limit) == true else { throw Problem.incompatible }
                            video = limit
                        }
                        if channel.videoTransport != nil, packet.datagrams == true, packet.budget != nil, video != nil, lane == nil {
                            let candidate = VideoLane()
                            lane = candidate
                            if let identity = try? await model.localIdentity(), stream === channel, validScope() {
                                do { try candidate.listen(on: channel, device: identity, peer: peer, loopback: loopbackOnly) }
                                catch { candidate.close() }
                            } else { candidate.close() }
                            guard stream === channel else { return }
                        }
                        lane?.enhanced = packet.fragmentLimit != nil
                        if capture != nil {
                            guard video != nil, sentFrame, queuedPulls.count < (packet.budget == nil ? 1 : 4) else { throw Problem.incompatible }
                            queuedPulls.append(packet)
                            continue
                        }
                        if !sentFrame { channel.arm(for: .seconds(4), problem: .lost) }
                        else if let i = model.host.guests.firstIndex(where: { $0.id == guest.id }),
                                model.host.guests[i].awaitingFrame {
                            model.host.guests[i].awaitingFrame = false
                        }
                        scheduleFrame(packet, channel: channel)
                    case .clipboardRead:
                        let access = interaction
                        guard offer.sharesClipboard == true, !model.demo, access.authorized, channel.closed == nil,
                              withinBudget(), let id = packet.clipboardID else { throw Problem.refused }
                        var reply = Packet(type: .clipboardReply, clipboardID: id)
                        let now = ContinuousClock.now
                        if model.host.sharesClipboard, access.canInteract,
                           lastRead.map({ now - $0 >= .milliseconds(250) }) ?? true {
                            lastRead = now
                            let bytes = desktop.readClipboard()
                            guard stream === channel, channel.closed == nil, validScope() else { throw Problem.refused }
                            if model.host.sharesClipboard, let bytes, Packet.plainText(bytes) != nil {
                                reply.clipboardText = bytes
                            }
                        }
                        channel.send(reply)
                    case .filesReady:
                        guard interaction.authorized, model.guestFiles == nil else { throw Problem.refused }
                        model.guestFiles = FileTransfer(allowed: { [weak self] in
                            guard let self else { return false }
                            return stream === channel && channel.closed == nil && sentFrame && validScope() && self.guest?.canControl == true
                        }, send: channel.sendFile)
                    case .file:
                        guard interaction.authorized, withinBudget(),
                              let files = model.guestFiles, let message = packet.file else { throw Problem.refused }
                        files.receive(message)
                    case .clipboard:
                        let access = interaction
                        guard offer.acceptsClipboard == true, access.authorized,
                              withinBudget(), let bytes = packet.clipboardText, let text = Packet.plainText(bytes)
                        else { throw Problem.refused }
                        let now = ContinuousClock.now
                        let ready = lastClipboard.map { now - $0 >= .milliseconds(250) } ?? true
                        let result: Packet.ClipboardResult
                        if !model.clipboardEnabled { result = .disabled }
                        else if ready && access.canInteract {
                            lastClipboard = now
                            result = desktop.writeClipboard(text) ? .copied : .retry
                        } else { result = .retry }
                        channel.send(Packet(type: .clipboardResult, clipboardResult: result))
                    case .input:
                        let access = interaction
                        guard access.authorized, let input = packet.input, input.valid,
                              withinBudget() else { throw Problem.refused }
                        if input.kind == .release {
                            if access.canRelease { desktop.release() }
                        } else if access.canInteract { desktop.inject(input) }
                    default: throw Problem.incompatible
                    }
                }
            } catch {
                if stream === channel { end(nil) }
            }
        }
    }

    func reply(_ id: UUID, allowControl: Bool?, trust: Bool = false) {
        guard let model, let request = model.incoming, request.id == id,
              let stream, stream.closed == nil else { return }
        if request.requestingTrust || trust {
            guard trust, desktop.supportsTrust, allowControl == true, model.windowPresented, model.panel == .incoming,
                  model.host.accepting, model.library.roles.host, !model.storageError,
                  desktop.screenAllowed, desktop.inputAllowed, request.requestingTrust || request.requestNumber != nil
            else { end(.denied); return }
            let pair = TrustedDevice(host: request.host, controller: request.controller, name: request.deviceName)
            if request.requestingTrust {
                guard model.grantTrust(pair) else { end(.denied); return }
            } else {
                // An attended controller can still decline the number check after the host agrees.
                pendingTrust = pair
            }
        }
        admit(request.controller, allowControl: allowControl, name: request.deviceName)
    }

    func cancelPendingTrust(_ device: TrustedDevice?) {
        if let pendingTrust, device == nil || device?.matches(pendingTrust) == true { end(.denied) }
    }

    func disconnectTrusted(_ device: TrustedDevice) {
        if relayPeer?.matches(device) == true { stopRelay() }
        guard currentController?.matches(device) == true else { return }
        end(.end)
    }

    private func admit(_ peer: Fingerprint, allowControl: Bool?, name: String?) {
        guard let model, let stream else { return }
        guard let control = allowControl, model.host.accepting || (accountSession && model.host.accountOnly), model.library.roles.host,
              desktop.screenAllowed, !control || desktop.inputAllowed else { end(.denied); return }
        let admitted = Host.Guest(name: name ?? String(peer.display.prefix(14)), canControl: control, awaitingFrame: true)
        desktop.begin()
        guest = admitted
        model.incoming = nil
        model.host.guests = [admitted]
        stream.extendApprovalForFirstPull()
        stream.send(Packet(type: .grant, control: control))
    }

    func releaseInput() { desktop.release() }

    struct Interaction {
        let canControl, sentFrame, validScope, reviewingFiles, pendingAudio: Bool

        var authorized: Bool { canControl && sentFrame && validScope }
        var canInteract: Bool { authorized && !reviewingFiles && !pendingAudio }
        var canRelease: Bool { authorized && !pendingAudio }
    }

    private func validScope() -> Bool {
        guard let guest, model?.library.roles.host == true, desktop.screenAllowed else { return false }
        return !guest.canControl || desktop.inputAllowed
    }

    private var audioRequest: Host.Guest.AudioRequest? {
        get { model?.host.guests.first?.audio }
        set {
            guard let model, let guest, model.host.guests.first?.id == guest.id else { return }
            model.host.guests[0].audio = newValue
        }
    }

    func answerAudio(_ id: UUID, allow: Bool) {
        guard let request = audioRequest, request.id == id, let channel = stream else { return }
        if allow && request.allowed { return }
        guard allow, sentFrame, channel.closed == nil, validScope(), model?.demo == false,
              let packets = try? desktop.startAudio() else {
            stopAudio(notify: true)
            return
        }
        audioRequest?.allowed = true
        audioTask = Task { [weak self] in
            for await bytes in packets {
                guard let self, !Task.isCancelled, self.stream === channel, self.audioRequest?.id == id,
                      channel.closed == nil, self.validScope() else { break }
                channel.send(Packet(type: .audio, size: bytes.count, audioID: request.stream), body: bytes)
            }
            if self?.audioRequest?.id == id { self?.stopAudio(notify: true) }
        }
    }

    private func stopAudio(notify: Bool = false) {
        guard let request = audioRequest else { return }
        audioRequest = nil
        audioTask?.cancel()
        audioTask = nil
        desktop.stopAudio()
        if notify { stream?.send(Packet(type: .audioStop, audioID: request.stream)) }
    }

    private func withinBudget() -> Bool {
        if ContinuousClock.now - inputWindow >= .seconds(1) {
            inputCount = 0
            inputWindow = .now
        }
        inputCount += 1
        return inputCount <= 1000
    }

    private func trackCursor(_ channel: Link) {
        guard cursorTask == nil else { return }
        cursorTask = Task { [weak self, weak channel] in
            var previous: CursorPosition?
            var serial: UInt64 = 0
            var lastReliable: ContinuousClock.Instant?
            var unsettled = false
            while !Task.isCancelled {
                guard let self, let channel, self.stream === channel, self.validScope() else { return }
                if let point = self.desktop.cursorPosition, point.valid {
                    let changed = point != previous
                    let due = lastReliable.map { ContinuousClock.now - $0 >= .milliseconds(100) } ?? true
                    if changed || (unsettled && due) {
                        previous = point
                        serial += 1
                        // A periodic reliable checkpoint also settles a lost final movement.
                        unsettled = !due && self.lane?.sendCursor(.init(serial: serial, point: point)) == true
                        if !unsettled {
                            channel.send(Packet(type: .cursor, cursor: point, cursorSerial: serial))
                            lastReliable = .now
                        }
                    }
                }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    private func scheduleFrame(_ packet: Packet, channel: Link) {
        guard let requested = packet.picture, let applied = desktop.choices.select(requested) else {
            channel.send(Packet(type: .unsupported))
            return
        }
        let limit = video
        let options = guest?.canControl == true && sentFrame ? packet.desktopOptions : nil
        capture = Task { [weak self] in
            guard let self else { return }
            do {
                let interval = Duration.seconds(1.0 / Double(applied.rate.rawValue))
                let deadline = lastCapture.map { $0 + interval }
                if let deadline {
                    try await Task.sleep(until: deadline,
                                         tolerance: .microseconds(100), clock: .continuous)
                }
                guard stream === channel, guest != nil, model?.library.roles.host == true,
                      !Task.isCancelled else { throw Problem.capture }
                // Recheck before any desktop action and immediately before every send.
                if options != nil && !validScope() { throw Problem.capture }
                let editing = model?.reviewingFiles == true || audioRequest?.allowed == false ? nil : options.flatMap { desktop.updateControls($0) }
                // Absorb small scheduler overruns without catching up after a stall.
                let now = ContinuousClock.now
                lastCapture = max(deadline ?? now, now - interval / 8)
                if packet.resetVideo == true {
                    if packet.burstLimit == nil { lane?.close(); lane = nil }
                    desktop.restartVideo()
                }
                desktop.tune(packet.budget, quality: packet.quality)
                if packet.budget != nil { trackCursor(channel) }
                let frame = try await desktop.capture(applied, video: limit)
                guard stream === channel, validScope(), !Task.isCancelled else { throw Problem.capture }
                missingFrame = false
                if let pendingTrust {
                    guard let model, model.host.accepting, !model.storageError, channel.closed == nil,
                          model.grantTrust(pendingTrust) else { end(.denied); return }
                    self.pendingTrust = nil
                }
                capture = nil
                sentFrame = true
                channel.arm(for: .seconds(3), problem: .lost)
                let header = Packet(type: .frame, picture: applied, size: frame.bytes.count,
                                    editingText: editing, parameters: frame.parameters,
                                    encodeMS: packet.budget != nil ? frame.encodeMS : nil, patch: frame.patch)
                if packet.datagrams == true, let params = frame.parameters, lane?.ready == true,
                   (try? VideoParameters.validate(frame.bytes, codec: params.codec, requireKey: true)) == nil,
                   let burst = lane?.transmit(frame.bytes, limit: packet.burstLimit, fragmentLimit: packet.fragmentLimit) {
                    channel.send(Packet(type: .burst, picture: applied, editingText: editing,
                                        parameters: params, encodeMS: frame.encodeMS, burst: burst))
                } else {
                    channel.send(header, body: frame.bytes)
                }
                if stream === channel, !queuedPulls.isEmpty {
                    scheduleFrame(queuedPulls.removeFirst(), channel: channel)
                }
            } catch {
                guard stream === channel else { return }
                let retry = error is MissingScreenSample && !missingFrame && validScope()
                    && model?.sharingInterruption == nil && !Task.isCancelled
                missingFrame = retry
                model?.hostIssue = .capture
                end(.captureFailed)
                if !retry { stopListening() }
            }
        }
    }

    func stopGuest(_ id: UUID) {
        if guest?.id == id {
            if receiving != nil { model?.acceptRelayed = false }
            else { end(.end) }
        }
    }

    private func checkSharing(_ model: Workspace) -> Bool {
        guard model.library.roles.host else { shutdown(); return false }
        guard desktop.screenAllowed else {
            if model.host.accepting || model.startingHost { model.hostIssue = .capture }
            shutdown()
            return false
        }
        return true
    }

    func permissionChanged() {
        guard let model, !model.demo, checkSharing(model) else { return }
        if !desktop.inputAllowed {
            closeCode()
            if guest?.canControl == true { end(.denied) }
        }
    }

    private func end(_ packet: Packet.Kind?) {
        accountSession = false
        stopAudio()
        let channel = stream
        stream = nil
        currentController = nil
        pendingTrust = nil
        channel?.onClose = nil
        capture?.cancel()
        capture = nil
        queuedPulls.removeAll()
        lane?.close()
        lane = nil
        cursorTask?.cancel()
        cursorTask = nil
        video = nil
        work?.cancel()
        work = nil
        desktop.finish()
        model?.guestFiles?.stop()
        model?.guestFiles = nil
        if model?.panel == .guestFiles { model?.panel = nil }
        model?.incoming = nil
        if model?.panel == .incoming { model?.panel = nil }
        if let guest {
            model?.host.sharesClipboard = false
            model?.host.stop(guest.id)
        }
        guest = nil
        lastCapture = nil
        sentFrame = false
        if let packet {
            channel?.arm(for: .seconds(1))
            // Cancelling with unread pulls can reset TCP before the viewer reads the revocation.
            channel?.send(Packet(type: packet))
        } else { channel?.close() }
    }

    func shutdown() {
        stopListening()
        end(.end)
    }
}
