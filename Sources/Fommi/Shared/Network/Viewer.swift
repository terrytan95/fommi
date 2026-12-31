import CoreGraphics
import Foundation
import Network

struct Comparison: Identifiable {
    let id = UUID()
    let host: Fingerprint
    let controller: Fingerprint
    var requestingTrust = false
    var deviceName: String?
    var requestNumber: String?

    // Legacy peers still require both sides of the manual comparison.
    var approvalName: String? {
        guard requestingTrust || requestNumber != nil else { return nil }
        return deviceName
    }
}

extension Workspace {
    func startViewer(_ computer: Computer, token: StreamKey, port: UInt16 = Packet.port,
                     retryAvailable: Bool = true, expectedPeer: Fingerprint? = nil, route: TailnetRoute? = nil,
                     authorized: CodeGrant? = nil, recovering: SessionRecovery? = nil) {
        guard !accessLocked, !demo, viewer == nil, session.key == token, session.target == computer.id else { return }
        let current = Viewer(workspace: self, record: computer, token: token,
                             port: port, retryAvailable: retryAvailable, expectedPeer: expectedPeer, route: route)
        viewer = current
        if let probe, probe.id != computer.id { paths[probe.id] = nil }
        paths[computer.id] = .checking
        session.onBlur = { [weak current] in current?.release() }
        current.start(authorized: authorized, recovering: recovering)
    }

    @discardableResult
    func sendControlKeys(_ events: [RemoteInput]) -> Bool {
        guard !demo, canvas, session.canControl, let viewer, !events.isEmpty,
              events.allSatisfy(\.valid) else { return false }
        session.blur()
        session.focus()
        defer { session.blur() }
        for event in events {
            guard viewer.send(event) else { return false }
        }
        return true
    }

    func applyPicture(_ requested: Picture) {
        if demo { applyDemoPicture(requested); return }
        guard let token = session.key, session.picture.requestID == nil else { return }
        _ = session.changePicture(requested, for: token)
    }

    func refreshPins() async {
        guard !demo, !library.computers.isEmpty else { return }
        do { pins = try await pairingStore.pins() }
        catch { if session.target == nil { session.finish(nil, reason: .secureStore) } }
    }

    func forgetPairing(_ id: UUID) async {
        guard !demo, session.target != id else { return }
        do {
            try await pairingStore.forget(id)
            library.clearRoutes(involving: id)
            pins[id] = nil
            paths[id] = nil
        } catch { if session.target == nil { session.finish(nil, reason: .secureStore) } }
    }
}

// One controller attempt owns one socket at a time. TLS is established before any
// metadata exchange. No input, history or canvas exists before a validated first frame.
@MainActor
final class Viewer {
    private weak var workspace: Workspace?
    private let record: Computer
    private let token: StreamKey
    private let port: UInt16
    private let retryAvailable: Bool
    private let expectedPeer: Fingerprint?
    private let route: TailnetRoute?
    private var link: Link?
    private var task: Task<Void, Never>?
    private var confirmed = false
    private var grant: Bool?
    private var streaming = false
    private var choices = PictureCapabilities.unknown
    private var outstanding: [(requested: Picture, id: UUID?, limit: Packet.Video?, sync: Bool, quic: Bool)] = []
    private var video: Packet.Video?
    private var lane: VideoLane?
    private let transportMode: TransportMode
    private var fragmentLimit: Int?
    private var cursorSerial: UInt64 = 0
    private var datagrams = false
    private var refinement = false
    private var awaitingKey = false
    private var relayLimit: Int?
    private var recovery = RelayRecovery()
    private var adaptive = false
    private var policy = StreamPolicy()
    private var probe: (id: UUID, sent: ContinuousClock.Instant)?
    // The settings UI can have a newer request in flight while earlier pulls drain.
    private var displayedPicture: Picture?
    private var decoder: VideoDecoder?
    private var mobileTarget = MobilePictureTarget()
    private var meter = FrameMeter()
    private var firstPull: ContinuousClock.Instant?
    private var context: SessionRecovery?

    var interruptedSession: SessionRecovery? {
        guard let model = active, var context, model.session.phase != .revoked,
              model.pins[record.id] == context.host,
              model.library.roles.controller, !model.storageError,
              model.library.computer(record.id)?.lastUsed != nil else { return nil }
        if model.session.phase == .connected { context.transform = model.session.transform }
        return context
    }

    init(workspace: Workspace, record: Computer, token: StreamKey, port: UInt16, retryAvailable: Bool,
         expectedPeer: Fingerprint? = nil, route: TailnetRoute? = nil) {
        self.route = route
        self.expectedPeer = expectedPeer
        self.workspace = workspace
        transportMode = workspace.transportMode
        self.record = record
        self.token = token
        self.port = port
        self.retryAvailable = retryAvailable
    }

    private var active: Workspace? {
        guard let workspace, workspace.viewer === self, workspace.session.key == token,
              task?.isCancelled != true else { return nil }
        return workspace
    }

    func start(authorized: CodeGrant? = nil, recovering: SessionRecovery? = nil) {
        context = recovering
        link = authorized?.channel
        task = Task { [weak self] in
            guard let self, let model = active else { return }
            do {
                if let authorized {
                    try await exchange(authorized.channel, comparison: authorized.peers, approved: authorized.offer)
                    return
                }
                let local = try await model.pairingStore.identity()
                let pins = try await model.pairingStore.pins()
                guard active != nil else { return }
                model.pins = pins
                let client = try local.credentials().fingerprint
                if let recovering {
                    guard recovering.target == record.id, pins[record.id] == recovering.host,
                          client == recovering.controller else { throw Problem.changedPeer }
                }
                let (channel, peer) = try await dial(local: local, pinned: pins[record.id])
                guard active != nil else { channel.close(); return }
                guard peer != client else { throw Problem.sameDevice }
                guard !pins.contains(where: { $0.key != record.id && $0.value == peer })
                else { throw Problem.duplicatePeer }
                let saved = pins[record.id]
                if let saved, saved != peer { throw Problem.changedPeer }
                var verified = saved != nil
                if saved == nil, let binding = model.tailnet.binding, channel.circuit == nil {
                    if let route, let address = model.endpoint, channel.embedded {
                        verified = await model.tailnet.ownsRoute(TailnetRoute(binding: route.binding, peer: route.peer, address: address))
                    }
                    #if os(macOS)
                    if !channel.embedded {
                        verified = await TailnetClient.owns(channel, binding: binding)
                    }
                    #endif
                    guard active != nil, model.tailnet.binding == binding else { throw Problem.cancelled }
                }
                try await exchange(channel, comparison: Comparison(host: peer, controller: client), verified: verified)
            } catch {
                failed(link?.closed ?? (error as? Problem ?? .identity))
            }
        }
    }

    private func dial(local: DeviceIdentity, pinned: Fingerprint?) async throws -> (Link, Fingerprint) {
        guard let option = record.bridge, route == nil, expectedPeer == nil else {
            return try await direct(record.addresses, local: local, pinned: pinned)
        }
        guard let model = active, let pinned, pinned == option.destination,
              option.computer != record.id, option.bridgePin != pinned,
              model.pins[option.computer] == option.bridgePin,
              let bridge = model.library.computer(option.computer) else { throw Problem.changedPeer }
        if option.automatic {
            do { return try await direct(record.directCandidates, local: local, pinned: pinned) }
            catch let reason as Problem {
                guard reason.permitsRelayFallback else { throw reason }
            }
        }
        let (carrier, _) = try await direct(bridge.addresses, local: local, pinned: option.bridgePin)
        do {
            guard active != nil, model.pins[option.computer] == option.bridgePin else { throw Problem.cancelled }
            carrier.arm(for: .seconds(80))
            carrier.send(Packet(type: .relayOpen, ticket: pinned.bytes, relayVideo: transportMode == .tcp ? nil : true))
            let reply = try await carrier.read()
            guard reply.type == .relayReady else { throw Problem.refused }
            let circuit = SessionCircuit(carrier, video: reply.relayVideo == true)
            let (inner, actual) = try await circuit.open(device: local, server: false)
            guard actual == pinned, model.pins[record.id] == pinned, active != nil else { throw Problem.changedPeer }
            link = inner
            model.viaBridge = bridge.displayName
            return (inner, actual)
        } catch {
            carrier.close()
            link = nil
            throw error
        }
    }

    private func direct(_ addresses: [String], local: DeviceIdentity, pinned: Fingerprint?) async throws -> (Link, Fingerprint) {
        if let pinned, let expectedPeer, pinned != expectedPeer { throw Problem.changedPeer }
        if let route, route.address != addresses.first || expectedPeer == nil { throw Problem.noRoute }
        let budget = DialBudget()
        var saved: [String: TailnetRoute]?
        var failure = Problem.unreachable
        for (index, address) in addresses.enumerated() {
            guard let model = active else { throw Problem.cancelled }
            var attempts: [TailnetRoute?] = [nil]
            // A directory selection is bound to a single peer. Saved, pinned
            // computers may also have an external system route to the same host.
            if let route {
                attempts = [TailnetRoute(binding: route.binding, peer: route.peer, address: address)]
            } else if expectedPeer == nil, pinned != nil, port == Packet.port, TailnetDevice.address(address) != nil {
                if saved == nil { saved = try await model.tailnet.savedRoutes(for: addresses) }
                if let path = saved?[address] { attempts.insert(path, at: 0) }
            }
            let binding = attempts[0]?.binding
            for (offset, path) in attempts.enumerated() {
                guard active != nil, binding == nil || model.tailnet.binding == binding else { throw Problem.cancelled }
                guard ContinuousClock.now < budget.deadline else { throw failure }
                do {
                    let candidate: Link
                    if let path {
                        guard path.address == TailnetDevice.address(address), port == Packet.port else { throw Problem.noRoute }
                        let tunnel = try await model.tailnet.relay(for: path)
                        guard active != nil else { throw Problem.cancelled }
                        candidate = try tunnel.open(local)
                    } else {
                        candidate = try Link(address: address, port: port, device: local)
                    }
                    link = candidate
                    let remaining = addresses.count - index + attempts.count - offset - 1
                    let peer = try await candidate.start(timeout: budget.timeout(remaining: remaining))
                    if let pinned, pinned != peer { throw Problem.changedPeer }
                    if let expectedPeer, expectedPeer != peer { throw Problem.changedPeer }
                    guard active != nil, binding == nil || model.tailnet.binding == binding else { throw Problem.cancelled }
                    model.endpoint = path?.address ?? candidate.selectedAddress ?? address
                    return (candidate, peer)
                } catch {
                    let problem = error as? Problem ?? (error is CancellationError ? .cancelled : .identity)
                    link?.close(problem)
                    link = nil
                    guard problem.permitsRelayFallback else { throw problem }
                    if problem != .unreachable { failure = problem }
                }
            }
        }
        throw failure
    }

    private func exchange(_ channel: Link, comparison: Comparison, approved: Packet? = nil, verified: Bool = false) async throws {
        let preferred = VideoDecoder.preferred
        let offer: Packet
        let check: RequestCheck?
        if let approved { offer = approved; check = nil }
        else {
            let name = PairDigits.localDeviceName
            let request = try RequestCheck(channel.connection, name: name)
            check = request
            channel.send(Packet(type: .hello, trust: verified ? true : nil,
                                requestName: name, requestCommitment: request.commitment(request.nonce), video: preferred))
            offer = try await channel.read()
        }
        if offer.type == .busy { throw Problem.busy }
        if offer.type == .captureFailed { throw Problem.capture }
        guard let model = active, let caps = offer.pictureOffer, preferred.supports(offer.video ?? .jpeg)
        else { throw Problem.incompatible }
        choices = caps
        video = offer.video
        policy.embedded = channel.embedded
        adaptive = offer.adaptive == true && video != nil
        refinement = adaptive && offer.refinement == true
        model.session.supportsQuality = refinement
        if offer.systemAudio == true { model.session.audio = .off }
        model.session.acceptsClipboard = offer.acceptsClipboard == true
        model.session.sharesClipboard = offer.sharesClipboard == true
        datagrams = transportMode != .tcp && channel.videoTransport != nil && adaptive && offer.datagrams == true && video != .jpeg
        if datagrams { fragmentLimit = offer.fragmentLimit }
        if datagrams && channel.circuit != nil { relayLimit = offer.burstLimit }
        guard choices.supports(model.session.picture.requested) else { throw Problem.pictureUnsupported }
        model.session.waitForApproval(token)
        if approved != nil {
            confirmed = true
            grant = true
            beginIfApproved()
        } else if offer.trust == true {
            guard verified else { throw Problem.changedPeer }
            // A pin or a verified account route skips comparison only. Still wait for the host's grant.
            confirmed = true
            channel.arm(for: .seconds(10))
        } else {
            channel.arm(for: .seconds(65))
            var prompt = comparison
            if let challenge = offer.requestChallenge {
                guard let check else { throw Problem.incompatible }
                channel.send(Packet(type: .requestReveal, requestNonce: check.nonce))
                prompt.requestNumber = check.number(controller: check.nonce, host: challenge)
                prompt.deviceName = record.displayName
            }
            model.pairing = prompt
            model.panel = .pairing
        }
        while active != nil {
            let packet = try await channel.read()
            guard active != nil else { return }
            switch packet.type {
            case .audio, .audioStop:
                guard streaming, offer.systemAudio == true, let id = packet.audioID,
                      model.session.phase == .connected else { throw Problem.incompatible }
                if packet.type == .audioStop {
                    if model.session.audio.id == id { model.session.audio = .stopped }
                    continue
                }
                // Drain in-flight packets after mute, including across a rapid off/on.
                let bytes = try await channel.readAudio(packet)
                guard active != nil, channel.closed == nil else { return }
                guard model.session.audio.id == id else { continue }
                guard model.session.media.currentDisplay(at: .now) != nil else { throw Problem.lost }
                do {
                    try model.session.audioPlayer.play(bytes)
                    if model.session.audio == .waiting(id) { model.session.audio = .receiving(id) }
                } catch {
                    model.session.audio = .stopped
                    channel.send(Packet(type: .audioStop, audioID: id))
                }
            case .lane:
                guard streaming, datagrams, lane == nil, let id = packet.laneID else { throw Problem.incompatible }
                let candidate = VideoLane()
                lane = candidate
                if fragmentLimit != nil {
                    candidate.enhanced = true
                    candidate.onCursor = { [weak self, weak candidate] sample in
                        guard let self, let candidate, candidate.ready, self.lane === candidate else { return }
                        self.showCursor(sample.point, serial: sample.serial)
                    }
                }
                do {
                    let device = try await model.pairingStore.identity()
                    guard active != nil, channel.closed == nil else { return }
                    try candidate.dial(on: channel, device: device, peer: comparison.host, nonce: id)
                } catch { candidate.close(); datagrams = false }
            case .cursor:
                guard streaming, adaptive, let point = packet.cursor else { throw Problem.incompatible }
                showCursor(point, serial: packet.cursorSerial)
            case .probe:
                guard streaming, let probe, probe.id == packet.probe else { throw Problem.incompatible }
                policy.echo((ContinuousClock.now - probe.sent).streamMS)
                self.probe = nil
            case .denied: throw Problem.refused
            case .end: throw Problem.ended
            case .captureFailed: throw Problem.capture
            case .clipboardReply:
                guard streaming, grant == true, offer.sharesClipboard == true else { throw Problem.incompatible }
                guard case let .waiting(id, deadline, copy) = model.session.clipboardRead,
                      id == packet.clipboardID else { continue }
                model.session.clipboardRead = .unavailable
                if clipboardReader != nil, ContinuousClock.now < deadline,
                   let bytes = packet.clipboardText, let text = Packet.plainText(bytes), copy(text) {
                    model.session.clipboardRead = .copied
                }
            case .file:
                guard streaming, grant == true, let files = model.session.files,
                      let message = packet.file else { throw Problem.incompatible }
                files.receive(message)
            case .clipboardResult:
                guard streaming, grant == true, model.session.clipboardState == .sending,
                      let result = packet.clipboardResult else { throw Problem.incompatible }
                model.session.nextClipboardWrite = ContinuousClock.now + .milliseconds(250)
                switch result {
                case .copied: model.session.clipboardState = .sent
                case .retry: model.session.clipboardState = .retry
                case .disabled: model.session.clipboardState = .disabled
                }
            case .grant:
                guard grant == nil, let control = packet.control else { throw Problem.incompatible }
                grant = control
                beginIfApproved()
            case .unsupported:
                guard streaming, outstanding.count == 1, let id = outstanding.first?.id,
                      model.session.picture.applied != nil else { throw Problem.pictureUnsupported }
                outstanding.removeAll()
                model.session.resolvePicture(id, for: token, result: nil)
                requestFrame()
            case .frame, .burst:
                guard streaming, let grant, let pending = outstanding.first, let applied = packet.picture,
                      (pending.limit ?? .jpeg).supports(packet.parameters?.codec ?? .jpeg),
                      choices.pairs.contains(applied), PictureCapabilities(pairs: [applied]).supports(pending.requested)
                else { throw Problem.incompatible }
                let bytes: Data?
                if let burst = packet.burst {
                    guard pending.quic, !pending.sync, lane != nil else { throw Problem.incompatible }
                    if awaitingKey || pending.limit != video {
                        lane?.discard(burst)
                        bytes = nil
                    } else {
                        bytes = await lane?.read(burst, relayFPS: channel.circuit == nil ? nil : applied.rate.rawValue)
                    }
                } else {
                    bytes = try await channel.readImage(packet)
                }
                guard active != nil, channel.closed == nil else { return }
                outstanding.removeFirst()
                // Drain requests that may depend on a lost delta. The next pull forces
                // a new random-access picture on the original authenticated connection.
                if pending.limit != video || (awaitingKey && !pending.sync) { requestFrame(); continue }
                guard let encoded = bytes else {
                    if let burst = packet.burst { lane?.discard(burst) }
                    policy.lost()
                    datagrams = relayLimit != nil && recovery.lost(laneReady: lane?.ready == true)
                    if !datagrams { lane?.close() }
                    decoder = nil
                    awaitingKey = true
                    requestFrame()
                    continue
                }
                if pending.sync && packet.patch != nil { throw Problem.incompatible }
                // Keep reset on every retry until a fresh frame actually decodes.
                if pending.id == nil && !pending.sync { requestFrame() }
                let decoding = ContinuousClock.now
                let image: DisplayFrame
                if let patch = packet.patch {
                    guard refinement, decoder != nil, displayedPicture == applied else { throw Problem.incompatible }
                    guard let base = model.session.media.currentDisplay(at: .now) else { throw Problem.lost }
                    image = try await patch.applying(encoded, to: base)
                } else if let parameters = packet.parameters {
                    let current = decoder ?? VideoDecoder()
                    decoder = current
                    do {
                        image = try await current.decode(encoded, parameters: parameters, resolution: applied.resolution)
                    } catch Problem.rendering {
                        guard let lower = parameters.codec.fallback else { throw Problem.rendering }
                        decoder = nil
                        video = lower
                        requestFrame()
                        continue
                    }
                } else {
                    decoder = nil
                    image = DisplayFrame(try await FrameCodec.decode(encoded, resolution: applied.resolution))
                }
                guard active != nil, channel.closed == nil else { return }
                if awaitingKey {
                    awaitingKey = false
                    policy.recovered += 1
                }
                image.onPresented = { [weak self] ms in self?.policy.presented(ms) }
                if var report = policy.record(bytes: encoded.count, encodeMS: packet.encodeMS,
                                              decodeMS: (ContinuousClock.now - decoding).streamMS,
                                              datagram: packet.burst != nil) {
                    if transportMode == .tcp { report.pathNote = L("TCP only") }
                    else if video == .jpeg { report.pathNote = L("Reliable frames only") }
                    else if recovery.retryAt != nil { report.pathNote = L("QUIC paused after loss") }
                    else if recovery.exhausted || (!datagrams && policy.lostFrames > 0) { report.pathNote = L("TCP after video loss") }
                    else if lane?.stopped == true || (datagrams && lane?.ready != true) { report.pathNote = L("QUIC unavailable") }
                    else if datagrams && !policy.useDatagrams(transportMode) { report.pathNote = L("TCP during network instability") }
                    else if datagrams && !report.usedDatagrams { report.pathNote = L("Reliable frames only") }
                    model.session.measurements = report
                    if adaptive && probe == nil {
                        let id = UUID()
                        probe = (id, .now)
                        channel.send(Packet(type: .probe, probe: id))
                    }
                }
                if let start = firstPull {
                    let duration = (ContinuousClock.now - start).components
                    model.firstFrameMS = Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
                    firstPull = nil
                }
                if displayedPicture == nil, let context, model.pins[record.id] != context.host { throw Problem.changedPeer }
                if model.pins[record.id] == nil {
                    try await model.pairingStore.remember(comparison.host, for: record.id)
                    guard active != nil, channel.closed == nil else { return }
                    model.pins[record.id] = comparison.host
                }
                let first = model.session.receive(image, token: token, identityVerified: confirmed,
                                                  inputAllowed: grant, video: packet.patch == nil ? packet.parameters?.codec ?? .jpeg : model.session.receivedVideo)
                if displayedPicture == nil {
                    if let context { model.session.transform = context.transform }
                    else {
                        context = SessionRecovery(target: record.id, host: comparison.host,
                                                  controller: comparison.controller, port: port, transform: .init())
                    }
                }
                if grant, offer.acceptsFiles == true, model.session.files == nil {
                    model.session.files = FileTransfer(allowed: { [weak self] in
                        guard let model = self?.active else { return false }
                        return !model.demo && model.session.canControl && model.session.media.currentDisplay(at: .now) != nil
                    }, send: channel.sendFile)
                    channel.send(Packet(type: .filesReady))
                }
                displayedPicture = applied
                model.session.updateTextFocus(model.controls.keyboardForText && packet.editingText == true,
                                              token: token)
                if let id = pending.id {
                    model.session.resolvePicture(id, for: token, result: applied)
                    meter = FrameMeter()
                    mobileTarget = MobilePictureTarget()
                } else if model.session.picture.applied != applied && model.session.picture.requestID == nil {
                    model.session.updateAutomatic(applied, for: token)
                    meter = FrameMeter()
                }
                if let fps = meter.receive(at: .now, refinement: packet.patch != nil) {
                    model.session.measure(fps, token: token)
                    if adaptive { policy.observe(fps: fps, target: applied.rate.rawValue, continuous: meter.continuous) }
                    if (adaptive || model.session.viewportPixels != nil), model.session.picture.requested.resolution == .auto {
                        mobileTarget.observe(fps: fps, applied: applied, continuous: meter.continuous)
                    }
                }
                if first {
                    let connected = Date()
                    model.library.update(record.id) { $0.lastUsed = connected }
                    if model.snapshots.enabled, !model.storageError, model.pins[record.id] == comparison.host,
                       model.library.computer(record.id)?.lastUsed == connected {
                        model.snapshots.save(image, for: .init(device: record.id, peer: comparison.host.bytes,
                                                              connected: connected))
                    }
                    model.openSession()
                }
                requestFrame()
            default: throw Problem.incompatible
            }
        }
    }

    func confirm(_ id: UUID) {
        guard let model = active, model.pairing?.id == id else { return }
        confirmed = true
        model.pairing = nil
        model.panel = nil
        beginIfApproved()
    }

    private func beginIfApproved() {
        guard confirmed, grant != nil, !streaming, let model = active else { return }
        guard model.session.negotiate(choices, token: token) else { failed(.pictureUnsupported); return }
        streaming = true
        firstPull = .now
        link?.onClose = { [weak self] problem in self?.failed(problem) }
        requestFrame()
    }

    private func showCursor(_ point: CursorPosition, serial: UInt64?) {
        // The first reliable position can precede the first decoded frame.
        guard let model = active, streaming else { return }
        if let serial {
            guard serial > cursorSerial else { return }
            cursorSerial = serial
        }
        model.session.remoteCursor = point
    }

    private func requestFrame() {
        guard let model = active else { return }
        let picture = model.session.picture
        let preset = refinement ? model.streamQuality : .balanced
        let desktop = adaptive ? CGSize(width: 1920, height: 1080) : nil
        let videoCap = refinement && video != .jpeg ? MobilePictureTarget.topTier : MobilePictureTarget.topTier - 1
        let target = mobileTarget.request(picture.requested, choices: choices,
                                          viewport: model.session.viewportPixels ?? desktop,
                                          aspect: model.session.frameAspect, quality: preset, maxTier: videoCap)
        let requested = policy.target(target, automatic: adaptive && picture.requested.rate == .auto, choices: choices)
        guard !awaitingKey || outstanding.isEmpty else { return }
        let window = adaptive ? min(policy.depth, preset == .responsive ? 2 : 5) : 2
        let depth = !awaitingKey && video != nil && picture.requestID == nil ? window : 1
        guard outstanding.count < depth, outstanding.allSatisfy({ $0.id == nil && $0.requested == requested && $0.limit == video })
        else { return }
        link?.arm(for: .seconds(3), problem: .lost)
        let settings = model.controls
        let request = model.canvas && model.session.canControl && (settings.keyboardForText || settings.fillWindows)
            ? DesktopOptions(keyboardForText: settings.keyboardForText, fillWindows: settings.fillWindows) : nil
        if !awaitingKey, video != .jpeg, recovery.resume() {
            lane = nil
            datagrams = true
        }
        // A recovery pull keeps the relay lane alive even during a temporary TCP preference.
        // The sync frame itself always travels over TLS.
        let keepRelay = awaitingKey && relayLimit != nil
        let quic = datagrams && video != .jpeg && (keepRelay || policy.useDatagrams(transportMode))
        let cap = quic ? fragmentLimit.map {
            policy.fragments(maximum: $0, fps: requested.rate.rawValue, relay: relayLimit != nil)
        } : nil
        while outstanding.count < depth {
            outstanding.append((requested, picture.requestID, video, awaitingKey, quic))
            link?.send(Packet(type: .pull, picture: requested, desktopOptions: request, video: video,
                              budget: adaptive ? policy.percent : nil,
                              datagrams: quic ? true : nil, resetVideo: awaitingKey ? true : nil,
                              quality: refinement ? preset : nil,
                              burstLimit: quic ? relayLimit.map { min($0, policy.burstLimit) } : nil,
                              fragmentLimit: cap))
        }
    }

    private var clipboardReader: Link? {
        guard let model = active, model.pendingSwitch == nil, confirmed, grant == true, streaming, !model.demo, model.canvas,
              model.panel == .keyboard, model.session.phase == .connected, model.session.canControl,
              model.session.sharesClipboard, model.session.media.currentDisplay(at: .now) != nil,
              let link, link.closed == nil else { return nil }
        return link
    }

    @discardableResult
    func requestClipboard(copy: @escaping @MainActor (String) -> Bool) -> Bool {
        guard let link = clipboardReader, let session = active?.session,
              session.clipboardRead.id == nil else { return false }
        let id = UUID()
        session.clipboardRead = .waiting(id, .now + .seconds(5), copy)
        link.send(Packet(type: .clipboardRead, clipboardID: id))
        return link.closed == nil
    }

    func setAudio(_ enabled: Bool) {
        guard let model = active, !model.demo, let link, link.closed == nil else { return }
        let session = model.session
        if enabled {
            guard model.pendingSwitch == nil, confirmed, streaming, session.phase == .connected, model.canvas,
                  session.media.currentDisplay(at: .now) != nil,
                  session.audio == .off || session.audio == .stopped else { return }
            let id = UUID()
            session.audio = .waiting(id)
            link.send(Packet(type: .audioRequest, audioID: id))
        } else if let id = session.audio.id {
            session.audio = .off
            link.send(Packet(type: .audioStop, audioID: id))
        }
    }

    @discardableResult
    func sendClipboard(_ text: String) -> Bool {
        guard let model = active, model.pendingSwitch == nil, confirmed, grant == true, streaming, !model.demo, model.canvas,
              model.session.canControl, model.session.acceptsClipboard, model.session.clipboardState != .sending,
              model.session.clipboardState != .disabled,
              model.session.media.currentDisplay(at: .now) != nil, let link, link.closed == nil else { return false }
        let bytes = Data(text.utf8.prefix(4097))
        guard Packet.plainText(bytes) != nil else { model.session.clipboardState = .invalid; return false }
        model.session.clipboardState = .sending
        link.send(Packet(type: .clipboard, clipboardText: bytes))
        return link.closed == nil
    }

    private var nextMotion = ContinuousClock.Instant.now
    private var latestMotion: RemoteInput?
    private var motionTimer: Task<Void, Never>?

    // Deliver the leading position immediately and keep only the latest sample
    // within four milliseconds. Never send an old move after a click or blur.
    private func finishMotion(on link: Link?) {
        motionTimer?.cancel()
        motionTimer = nil
        defer { latestMotion = nil }
        if let latestMotion, let link {
            nextMotion = .now + .milliseconds(4)
            link.send(Packet(type: .input, input: latestMotion))
        }
    }

    // This reports local queue admission only. The peer can still reject input.
    @discardableResult
    func send(_ event: RemoteInput) -> Bool {
        guard let model = active, model.pendingSwitch == nil, confirmed, grant == true, streaming, model.canvas,
              model.session.focused, model.session.canControl, let link,
              model.session.media.currentDisplay(at: .now) != nil, event.valid, link.closed == nil else { return false }
        if event.kind == .move {
            latestMotion = event
            if ContinuousClock.now >= nextMotion {
                finishMotion(on: link)
            } else if motionTimer == nil {
                motionTimer = Task { [weak self, deadline = nextMotion] in
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard let self, !Task.isCancelled else { return }
                    self.motionTimer = nil
                    guard let event = self.latestMotion else { return }
                    self.latestMotion = nil
                    self.send(event)
                }
            }
            return link.closed == nil
        }
        finishMotion(on: event.kind == .release ? nil : link)
        link.send(Packet(type: .input, input: event))
        return link.closed == nil
    }

    func release() {
        finishMotion(on: nil)
        if streaming && grant == true { link?.send(Packet(type: .input, input: .init(kind: .release))) }
    }

    private func failed(_ problem: Problem) {
        guard let model = active else { return }
        let recovery = problem == .lost || problem.permitsRelayFallback ? interruptedSession : nil
        // A dropped relay may mean either host revoked access. Require a new user action.
        if problem == .lost, model.viaBridge == nil, link?.embedded == false, retryAvailable,
           model.session.phase == .connected, let recovery {
            model.stopViewer()
            model.session.invalidate(token, reason: .reconnecting)
            if let next = model.session.key {
                model.startViewer(record, token: next, port: port, retryAvailable: false,
                                  expectedPeer: expectedPeer, route: route, recovering: recovery)
            }
        } else { model.disconnect(problem, recovery: recovery) }
    }

    func stop() {
        if let model = active {
            model.session.stopTransfers()
            if model.panel == .files { model.panel = nil }
        }
        displayedPicture = nil
        lane?.close()
        task?.cancel()
        task = nil
        link?.onClose = nil
        if streaming || confirmed {
            release()
            link?.arm(for: .seconds(1))
            link?.send(Packet(type: .end), thenClose: true)
        } else { link?.close() }
        link = nil
    }
}
