import Foundation
import Network

@MainActor
protocol HostDesktop: AnyObject {
    var screenAllowed: Bool { get }
    var inputAllowed: Bool { get }
    var choices: PictureCapabilities { get }
    func begin()
    func updateControls(_ options: DesktopOptions) -> Bool?
    func capture(_ settings: Picture, video: Packet.Video?) async throws -> EncodedFrame
    func inject(_ event: RemoteInput)
    func release()
    func finish()
}

extension Workspace {
    func allowConnections(_ enabled: Bool) {
        if demo { host.accepting = enabled; return }
        if !enabled {
            service?.stopListening()
            return
        }
        recheck()
        guard library.roles.host, host.permissions[.screen] == .available else {
            hostIssue = .capture
            return
        }
        if service == nil { service = HostService(model: self, desktop: MacDesktop()) }
        service?.start()
    }

    func stopGuest(_ id: UUID) {
        if demo { host.stop(id) }
        else { service?.stopGuest(id) }
    }

    func stopSharing() {
        service?.shutdown()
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
    private var listener: Listener?
    private var startID: UUID?
    private var candidates: [ObjectIdentifier: Link] = [:]
    private var stream: Link?
    private var guest: Host.Guest?
    private var work: Task<Void, Never>?
    private var capture: Task<Void, Never>?
    private var queuedPull: Packet?
    private var video: Packet.Video?
    private var lastCapture: ContinuousClock.Instant?
    private var sentFrame = false
    private var inputCount = 0
    private var inputWindow = ContinuousClock.now

    init(model: Workspace, desktop: any HostDesktop, loopbackOnly: Bool = false) {
        self.model = model
        self.desktop = desktop
        self.loopbackOnly = loopbackOnly
    }

    var port: UInt16? { listener?.port }

    func start() {
        guard let model, !model.demo, model.library.roles.host, desktop.screenAllowed,
              !model.host.accepting, !model.startingHost else { return }
        let id = UUID()
        startID = id
        model.hostIssue = nil
        model.startingHost = true
        Task { [weak self] in
            do {
                let identity = try await model.pairingStore.identity()
                guard let self, startID == id, model.library.roles.host, desktop.screenAllowed else {
                    if self?.startID == id { self?.stopListening() }
                    return
                }
                let local = try identity.credentials().fingerprint
                let current = try Listener(device: identity, loopbackOnly: loopbackOnly)
                listener = current
                current.start { [weak self] error in
                    guard let self, startID == id else { return }
                    model.startingHost = false
                    model.host.accepting = error == nil
                    model.hostIssue = error
                } accept: { [weak self] connection in
                    guard let self, startID == id, model.host.accepting, stream == nil, candidates.count < 3 else {
                        connection.cancel()
                        return
                    }
                    accept(connection, local: local)
                }
            } catch {
                guard self?.startID == id else { return }
                self?.stopListening()
                model.hostIssue = error as? Problem ?? .cannotListen
            }
        }
    }

    func stopListening() {
        startID = nil
        listener?.stop()
        listener = nil
        let pending = candidates.values
        candidates.removeAll()
        for channel in pending { channel.close() }
        model?.startingHost = false
        model?.host.accepting = false
        if guest == nil { end(.denied) }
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
                guard let self, candidates[id] === channel, stream == nil, model.host.accepting,
                      model.library.roles.host, desktop.screenAllowed else { throw Problem.busy }
                if first.type == .availability {
                    // No approval, capture, input or device data in this single-use exchange.
                    channel.arm(for: .seconds(2))
                    channel.send(Packet(type: .availabilityReply, control: desktop.inputAllowed), thenClose: true)
                    return
                }
                guard first.type == .hello else { throw Problem.incompatible }
                candidates[id] = nil
                video = first.video.map { VideoEncoder.preferred(for: $0) }
                beginRequest(channel, local: local, peer: peer, model: model)
            } catch { channel.close() }
        }
    }

    private func beginRequest(_ channel: Link, local: Fingerprint, peer: Fingerprint, model: Workspace) {
        stream = channel
        channel.onClose = { [weak self, weak channel] _ in
            guard let self, self.stream === channel else { return }
            self.end(nil)
        }
        work = Task { [weak self] in
            guard let self else { return }
            do {
                guard stream === channel, model.host.accepting else { return }
                channel.arm(for: .seconds(60))
                model.incoming = Comparison(host: local, controller: peer)
                var offer = Packet.offer(desktop.choices)
                offer.video = video
                channel.send(offer)
                while stream === channel {
                    let packet = try await channel.read()
                    guard stream === channel else { return }
                    if packet.type == .end { end(nil); return }
                    guard let guest else { throw Problem.refused }
                    switch packet.type {
                    case .pull:
                        guard packet.picture != nil else { throw Problem.incompatible }
                        if let limit = packet.video {
                            guard video?.supports(limit) == true else { throw Problem.incompatible }
                            video = limit
                        }
                        if capture != nil {
                            guard video != nil, sentFrame, queuedPull == nil else { throw Problem.incompatible }
                            queuedPull = packet
                            continue
                        }
                        if !sentFrame { channel.arm(for: .seconds(4), problem: .lost) }
                        else if let i = model.host.guests.firstIndex(where: { $0.id == guest.id }),
                                model.host.guests[i].awaitingFrame {
                            model.host.guests[i].awaitingFrame = false
                        }
                        scheduleFrame(packet, channel: channel)
                    case .input:
                        guard guest.canControl, sentFrame, let input = packet.input, input.valid,
                              validScope(), withinBudget() else { throw Problem.refused }
                        if input.kind == .release { desktop.release() }
                        else { desktop.inject(input) }
                    default: throw Problem.incompatible
                    }
                }
            } catch {
                if stream === channel { end(nil) }
            }
        }
    }

    func reply(_ id: UUID, allowControl: Bool?) {
        guard let model, let request = model.incoming, request.id == id, let stream else { return }
        guard let control = allowControl, model.host.accepting, model.library.roles.host,
              desktop.screenAllowed, !control || desktop.inputAllowed else { end(.denied); return }
        let admitted = Host.Guest(name: String(request.controller.display.prefix(14)), canControl: control, awaitingFrame: true)
        desktop.begin()
        guest = admitted
        model.incoming = nil
        model.host.guests = [admitted]
        stream.extendApprovalForFirstPull()
        stream.send(Packet(type: .grant, control: control))
    }

    private func validScope() -> Bool {
        guard let guest, model?.library.roles.host == true, desktop.screenAllowed else { return false }
        return !guest.canControl || desktop.inputAllowed
    }

    private func withinBudget() -> Bool {
        if ContinuousClock.now - inputWindow >= .seconds(1) {
            inputCount = 0
            inputWindow = .now
        }
        inputCount += 1
        return inputCount <= 1000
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
                if let lastCapture {
                    try await Task.sleep(until: lastCapture + .seconds(1.0 / Double(applied.rate.rawValue)),
                                         tolerance: .microseconds(100), clock: .continuous)
                }
                guard stream === channel, guest != nil, model?.library.roles.host == true,
                      !Task.isCancelled else { throw Problem.capture }
                // Recheck before any desktop action and immediately before every send.
                if options != nil && !validScope() { throw Problem.capture }
                let editing = options.flatMap { desktop.updateControls($0) }
                lastCapture = .now
                let frame = try await desktop.capture(applied, video: limit)
                guard stream === channel, validScope(), !Task.isCancelled else { throw Problem.capture }
                capture = nil
                sentFrame = true
                channel.arm(for: .seconds(3), problem: .lost)
                channel.send(Packet(type: .frame, picture: applied, size: frame.bytes.count,
                                    editingText: editing, parameters: frame.parameters), body: frame.bytes)
                if stream === channel, let next = queuedPull {
                    queuedPull = nil
                    scheduleFrame(next, channel: channel)
                }
            } catch {
                guard stream === channel else { return }
                model?.hostIssue = .capture
                end(.captureFailed)
                stopListening()
            }
        }
    }

    func stopGuest(_ id: UUID) {
        if guest?.id == id { end(.end) }
    }

    func permissionChanged() {
        guard let model, !model.demo else { return }
        if !model.library.roles.host || !desktop.screenAllowed { shutdown() }
        else if guest?.canControl == true && !desktop.inputAllowed { end(.denied) }
    }

    private func end(_ packet: Packet.Kind?) {
        let channel = stream
        stream = nil
        channel?.onClose = nil
        capture?.cancel()
        capture = nil
        queuedPull = nil
        video = nil
        work?.cancel()
        work = nil
        desktop.finish()
        model?.incoming = nil
        if model?.panel == .incoming { model?.panel = nil }
        if let guest { model?.host.stop(guest.id) }
        guest = nil
        lastCapture = nil
        sentFrame = false
        if let packet {
            channel?.arm(for: .seconds(1))
            channel?.send(Packet(type: packet), thenClose: true)
        } else { channel?.close() }
    }

    func shutdown() {
        stopListening()
        end(.end)
    }
}
