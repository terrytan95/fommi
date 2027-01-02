import CoreGraphics
import Foundation
import Network
import Observation

enum AppearanceMode: String, CaseIterable { case system, light, dark }
enum SectionID: String, CaseIterable { case recent, all, favorites, tailscale, settings }
enum SetupStep: Hashable { case welcome, roles, permission(Capability), check, ready }
enum Panel: Identifiable, Hashable {
    case computer(UUID?), picture(UUID?), permission(Capability), keyboard, pairing, incoming
    case pairingCode, files
    #if os(macOS)
    case controlCode, guestFiles
    #endif
    #if os(iOS)
    case controls, voice
    #endif
    var id: Self { self }
}

@MainActor @Observable
final class Workspace {
    var appLock: AppLock?
    var accessLocked: Bool { appLock?.isLocked == true }
    static let storageKey = "Fommi.library.v1"
    static let controlsKey = "Fommi.controls.v1"
    private static let appearanceKey = "Fommi.appearance"
    private static let frostKey = "Fommi.frostedBackground"
    private static let clipboardKey = "Fommi.clipboardText"
    var clipboardEnabled = false {
        didSet {
            if !clipboardEnabled { clipboardMarker = nil }
            storage?.set(clipboardEnabled, forKey: Self.clipboardKey)
        }
    }
    var frostedBackground: Bool {
        didSet { storage?.set(frostedBackground, forKey: Self.frostKey) }
    }
    private static let transportKey = "Fommi.transport"
    var transportMode = TransportMode.auto {
        didSet { storage?.set(transportMode.rawValue, forKey: Self.transportKey) }
    }
    private static let streamQualityKey = "Fommi.streamQuality"
    var streamQuality = StreamQuality.balanced {
        didSet { storage?.set(streamQuality.rawValue, forKey: Self.streamQualityKey) }
    }
    private static let colorThemeKey = "Fommi.colorTheme"
    var colorTheme: ColorTheme {
        didSet { storage?.set(colorTheme.rawValue, forKey: Self.colorThemeKey) }
    }
    private static let languageKey = "Fommi.language"
    var language: AppLanguage {
        didSet { storage?.set(language.rawValue, forKey: Self.languageKey) }
    }
    private let storage: UserDefaults?
    private(set) var controlsError = false
    var controls = ControlPreferences() {
        didSet {
            guard oldValue != controls else { return }
            session.blur()
            guard let storage, !controlsError else { return }
            guard controls.valid, let data = try? JSONEncoder().encode(controls) else {
                controlsError = true
                return
            }
            storage.set(data, forKey: Self.controlsKey)
        }
    }
    var appearance: AppearanceMode {
        didSet { storage?.set(appearance.rawValue, forKey: Self.appearanceKey) }
    }
    let demo: Bool
    let snapshots: SessionSnapshots
    let tailnet: TailnetDirectory
    var sections: [SectionID] { SectionID.allCases.filter { !demo || $0 != .tailscale } }
    let session: Session
    private(set) var storageError = false
    var library: Library {
        didSet {
            if let recovery = session.recovery,
               !library.roles.controller || library.computer(recovery.target)?.lastUsed == nil {
                session.recovery = nil
            }
            if !demo, !library.roles.controller { invalidatePaths() }
            if !demo, !paths.isEmpty, oldValue.computers != library.computers {
                for id in paths.keys {
                    let before = oldValue.computer(id), after = library.computer(id)
                    let bridge = before?.bridge?.computer
                    if before?.addresses != after?.addresses || before?.bridge != after?.bridge ||
                        (bridge != nil && oldValue.computer(bridge)?.addresses != library.computer(bridge)?.addresses) {
                        paths[id] = nil
                    }
                }
            }
            #if os(macOS)
            if oldValue.roles.controller && !library.roles.controller { relayEnabled = false }
            #endif
            guard let storage, !storageError, library != oldValue else { return }
            if snapshots.enabled {
                let retained = Set(library.computers.filter { $0.lastUsed != nil }.map(\.id))
                for old in oldValue.computers where old.lastUsed != nil && !retained.contains(old.id) {
                    snapshots.forget(old.id)
                }
            }
            let encoder = JSONEncoder()
            encoder.userInfo[Picture.libraryFormat] = true
            guard library.valid, let data = try? encoder.encode(library) else {
                storageError = true
                return
            }
            storage.set(data, forKey: Self.storageKey)
        }
    }
    var host = Host()
    @ObservationIgnored private var pathUpdates: Task<Void, Never>?
    @ObservationIgnored var probe: (id: UUID, task: Task<Void, Never>)?
    var paths: [UUID: PathStatus] = [:] {
        didSet {
            if let probe, paths[probe.id] != .probing {
                probe.task.cancel()
                self.probe = nil
            }
        }
    }
    @ObservationIgnored var viewer: Viewer?
    private(set) var identityExpiring = false

    func refreshIdentityStatus(at now: Date = .now) async {
        guard !demo, !accessLocked else { return }
        do {
            let existing = try await pairingStore.storedIdentity()
            guard !Task.isCancelled, !accessLocked else { return }
            identityExpiring = existing?.expiresSoon(at: now) == true
        } catch {
            // A locked keychain cannot clear an existing expiry warning.
        }
    }

    func localIdentity() async throws -> DeviceIdentity {
        let identity = try await pairingStore.identity()
        identityExpiring = identity.expiresSoon()
        return identity
    }

    @ObservationIgnored var pairingStore: any PairingStore = DeviceKeychain.shared
    var pins: [UUID: Fingerprint] = [:] {
        didSet {
            if let recovery = session.recovery, pins[recovery.target] != recovery.host {
                session.recovery = nil
            }
            if let marker = clipboardMarker, pins[marker.target] != marker.pin { clipboardMarker = nil }
            for id in paths.keys where paths[id] != .checking {
                if oldValue[id] != pins[id] { paths[id] = nil }
                else if let bridge = library.computer(id)?.bridge?.computer, oldValue[bridge] != pins[bridge] {
                    paths[id] = nil
                }
            }
            for (id, previous) in oldValue where pins[id] != previous { snapshots.forget(id) }
            #if os(macOS)
            if relayTargets.contains(where: { pins[$0.key] != $0.value }) {
                relayTargets = relayTargets.filter { pins[$0.key] == $0.value }
            }
            #endif
        }
    }
    var pairing: Comparison?
    var pairingByCode = false
    var codeAttempt: CodeAttempt?
    var controllerInactive = false
    var holdingCodeGrant = false
    private(set) var deletingDevice: UUID?
    var trustChallenge: Comparison?
    var endpoint: String?
    var viaBridge: String?
    var firstFrameMS: Int?
    #if os(macOS)
    @ObservationIgnored var service: HostService?
    private static let denyAccountKey = "Fommi.tailnet.disableAccountAccess"
    var allowAccountAccess = true {
        didSet { storage?.set(!allowAccountAccess, forKey: Self.denyAccountKey) }
    }
    var accountBinding: String? {
        guard !demo, !storageError, library.finishedSetup, library.roles.host, allowAccountAccess,
              let binding = tailnet.binding, binding.hasPrefix("local:") else { return nil }
        return binding
    }
    let sharingPower = SharingPower()
    var sharingInterruption: SharingInterruption?
    var guestFiles: FileTransfer?
    var reviewingFiles: Bool { panel == .guestFiles || panel == .files }
    private var displayList: [HostDisplay]?
    var hostDisplays: [HostDisplay] { displayList ?? [] }
    private(set) var sharedDisplay: HostDisplay?
    var displayLocked: Bool { startingHost || host.listening || !host.guests.isEmpty }

    func updateDisplays(_ displays: [HostDisplay], singleScreen: Bool = false) {
        guard !demo, displays != displayList else { return }
        let initial = displayList == nil
        stopSharing()
        service = nil
        displayList = displays
        sharedDisplay = initial && singleScreen && displays.count == 1 && displays[0].isMain ? displays[0] : nil
    }

    func selectDisplay(_ display: HostDisplay) {
        guard !demo, !displayLocked, hostDisplays.contains(display), sharedDisplay != display else { return }
        service?.shutdown()
        service = nil
        sharedDisplay = display
    }
    @ObservationIgnored let invitation = PairingInvite()
    @ObservationIgnored var trustStore: any HostTrustStore = KeychainTrustStore()
    var trustedDevices: [TrustedDevice] = []
    var trustReadFailed = false
    // Relay authority lasts only for this sharing period, never across launches.
    var relayEnabled = false {
        didSet {
            if !relayEnabled { relayTargets = [:] }
        }
    }
    var relayTargets: [UUID: Fingerprint] = [:] {
        didSet { if relayTargets != oldValue { service?.stopRelay() } }
    }
    var acceptRelayed = false {
        didSet { if !acceptRelayed { service?.stopRelay() } }
    }
    var relayActivity: String?
    var incoming: Comparison?
    var controlCode: ControlCode?
    var codeExhausted = false
    var hostIssue: Problem?
    var startingHost = false
    var hostConnectionBusy = false
    var revealSharing = false
    var windowPresented = true
    #endif
    var section = SectionID.recent
    var selection: UUID?
    var search = ""
    #if os(iOS)
    var automaticKeyboard = false
    #endif
    var panel: Panel? {
        didSet {
            if oldValue == .computer(nil), panel != oldValue {
                codeAttempt?.result.cancel()
                codeAttempt = nil
            }
            if oldValue == .keyboard && panel != .keyboard { session.clipboardRead = .idle }
            if reviewingIdentity { pendingSwitch = nil }
            #if os(iOS)
            if panel != .keyboard { automaticKeyboard = false }
            #endif
            #if os(macOS)
            if oldValue == .pairingCode && panel != .pairingCode { invitation.stop() }
            if oldValue == .controlCode && panel != .controlCode { service?.closeCode() }
            if reviewingFiles { service?.releaseInput() }
            #endif
        }
    }
    #if os(macOS)
    private static let setupProgressKey = "Fommi.setup.reviewPermissions"
    #endif
    var setup: SetupStep? {
        didSet {
            #if os(macOS)
            guard !demo, !storageError else { return }
            switch setup {
            case .permission, .check, .ready: storage?.set(true, forKey: Self.setupProgressKey)
            case .welcome: break  // The initial welcome view precedes the launch preflight.
            case .roles, nil: storage?.removeObject(forKey: Self.setupProgressKey)
            }
            #endif
        }
    }
    var showCanvas = false
    var pictureOpen = false
    var drawerOpen = false
    struct SwitchRequest {
        let id = UUID()
        let stream: StreamKey
        let target: Computer
        let pin: Fingerprint?
    }
    private(set) var pendingSwitch: SwitchRequest?
    var waitInDemo = false


    init(storage: UserDefaults = .standard, snapshotFolder: URL? = nil) {
        demo = false
        self.storage = storage
        snapshots = SessionSnapshots(storage: storage, folder: snapshotFolder)
        self.tailnet = TailnetDirectory(store: storage)
        language = storage.string(forKey: Self.languageKey).flatMap(AppLanguage.init(rawValue:)) ?? .system
        transportMode = storage.string(forKey: Self.transportKey).flatMap(TransportMode.init(rawValue:)) ?? .auto
        streamQuality = storage.string(forKey: Self.streamQualityKey).flatMap(StreamQuality.init(rawValue:)) ?? .balanced
        colorTheme = storage.string(forKey: Self.colorThemeKey).flatMap(ColorTheme.init(rawValue:)) ?? .mint
        appearance = storage.string(forKey: Self.appearanceKey).flatMap(AppearanceMode.init(rawValue:)) ?? .system
        frostedBackground = storage.bool(forKey: Self.frostKey)
        clipboardEnabled = storage.bool(forKey: Self.clipboardKey)
        session = Session(demo: false)
        let decoder = JSONDecoder()
        decoder.userInfo[Picture.libraryFormat] = true
        if let data = storage.data(forKey: Self.storageKey),
           let saved = try? decoder.decode(Library.self, from: data), saved.valid {
            library = saved
        } else {
            library = Library()
            storageError = storage.object(forKey: Self.storageKey) != nil
        }
        #if os(macOS)
        setup = library.finishedSetup ? nil : .welcome
        allowAccountAccess = !storage.bool(forKey: Self.denyAccountKey)
        #endif
        if let data = storage.data(forKey: Self.controlsKey),
           let settings = try? JSONDecoder().decode(ControlPreferences.self, from: data), settings.valid {
            controls = settings
        } else {
            controlsError = storage.object(forKey: Self.controlsKey) != nil
        }
        // The initial path is a baseline, never proof that a computer is reachable.
        pathUpdates = Task { [weak self] in
            for await _ in NWPathMonitor().dropFirst() {
                guard let self, !Task.isCancelled else { return }
                self.invalidatePaths()
            }
        }
    }

    deinit { pathUpdates?.cancel(); probe?.task.cancel() }

    func invalidatePaths() {
        if !demo && !paths.isEmpty { paths.removeAll() }
    }

    // This initializer has no persistent store, even when entered from a normal launch.
    init(demoAt date: Date, appearance: AppearanceMode = .system, language: AppLanguage = .system,
         colorTheme: ColorTheme = .mint, frostedBackground: Bool = false) {
        self.frostedBackground = frostedBackground
        self.colorTheme = colorTheme
        demo = true
        snapshots = SessionSnapshots(storage: nil)
        self.appearance = appearance
        self.language = language
        storage = nil
        tailnet = TailnetDirectory(store: nil)
        session = Session(demo: true)
        var sample = Library()
        var routes = [UUID: PathStatus]()
        sample.finishedSetup = true
        let fixtures: [(String, DeviceKind, PathStatus, TimeInterval)] = [
            ("Mac mini", .mini, .available(.lan, checkedAt: date), 360),
            ("Windows PC", .pc, .available(.tailscale, checkedAt: date), 86_400),
            ("MacBook Air", .laptop, .unreachable, 5 * 86_400)
        ]
        for (index, item) in fixtures.enumerated() {
            var computer = Computer(name: item.0, addresses: ["demo-\(index).invalid"], kind: item.1)
            computer.lastUsed = date.addingTimeInterval(-item.3)
            routes[computer.id] = item.2
            sample.computers.append(computer)
            if index < 2 { sample.toggleFavorite(computer.id) }
        }
        library = sample
        paths = routes
        selection = sample.computers.first?.id
    }

    var needsQuitConfirmation: Bool {
        #if os(macOS)
        if relayActivity != nil { return true }
        #endif
        return session.target != nil || !host.guests.isEmpty
    }
    var canvas: Bool { showCanvas && session.established }
    var automaticClipboardSession: StreamKey? {
        guard clipboardEnabled, !demo, canvas, pendingSwitch == nil, panel == nil || panel == .keyboard,
              session.phase == .connected, session.canControl, session.acceptsClipboard,
              session.clipboardState != .disabled else { return nil }
        return session.key
    }

    // Keep a change counter only. Never queue clipboard contents across app switches.
    struct ClipboardMarker {
        let key: StreamKey
        let target: UUID
        let pin: Fingerprint
        let count: Int
        var expires: ContinuousClock.Instant?
    }
    @ObservationIgnored var clipboardMarker: ClipboardMarker?

    func newCopy(_ count: Int, starting: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        guard let key = automaticClipboardSession, let target = session.target,
              let pin = pins[target] else { clipboardMarker = nil; return false }
        let previous = clipboardMarker
        clipboardMarker = ClipboardMarker(key: key, target: target, pin: pin, count: count)
        guard let previous, previous.target == target, previous.pin == pin,
              previous.count != count else { return false }
        if let expires = previous.expires { return now < expires }
        return !starting && previous.key == key
    }

    var capabilities: PictureCapabilities { demo ? .demo : .jpeg }
    var steps: [SetupStep] {
        [.welcome, .roles] + library.roles.permissions.map(SetupStep.permission) + [.check, .ready]
    }

    #if os(macOS)
    // Remember the stage only. Re-evaluate every grant after any system or manual relaunch.
    func resumeSetup(recheckingInput: Bool = false, using check: (Capability) -> Access = MacPermissions.preflight) {
        guard !demo, !storageError else { return }
        if !library.finishedSetup, setup != nil, storage?.bool(forKey: Self.setupProgressKey) == true {
            recheck(using: check)
            setup = library.roles.permissions.first { host.permissions[$0] != .available }
                .map(SetupStep.permission) ?? .check
        }
        // A restart from Input should not send the user back to a skipped screen step.
        if recheckingInput && setup != .check { restoreInputReview() }
    }
    #endif

    func endSetup(openSharing: Bool = false) {
        library.finishedSetup = true
        setup = nil
        #if os(macOS)
        if openSharing { openSharingSettings(); return }
        #endif
        navigate(.recent)
    }

    var canToggleDemo: Bool {
        !accessLocked && appLock?.operation == nil && (demo || (!needsQuitConfirmation && !pairingByCode && !host.listening))
    }

    private var reviewingIdentity: Bool { panel == .pairing || panel == .incoming }

    func navigate(_ destination: SectionID) {
        guard !reviewingIdentity, !(demo && destination == .tailscale) else { return }
        if destination != .tailscale { tailnet.clear() }
        showCanvas = false
        session.blur()
        section = destination
        search = ""
        panel = nil
        drawerOpen = false
    }

    func openSession(picture: Bool = false) {
        guard session.established, !reviewingIdentity else { return }
        panel = nil
        setup = nil
        showCanvas = true
        if picture { pictureOpen = true; session.blur() }
    }

    func canDeleteDevice(_ computer: Computer) -> Bool {
        guard !accessLocked, !storageError, !pairingByCode, deletingDevice == nil,
              panel == nil, pendingSwitch == nil, library.computer(computer.id) == computer,
              session.target != computer.id,
              library.computer(session.target)?.bridge?.computer != computer.id else { return false }
        #if os(macOS)
        if relayActivity != nil && relayTargets[computer.id] != nil { return false }
        #endif
        return true
    }

    func deleteDevice(_ computer: Computer) async throws {
        guard canDeleteDevice(computer) else { throw Problem.busy }
        let id = computer.id
        deletingDevice = id
        defer { deletingDevice = nil }

        // Fail before changing the library if the outbound pairing cannot be removed.
        if !demo { try await pairingStore.forget(id) }
        var updated = library
        updated.favorites.removeAll { $0 == id }
        updated.computers.removeAll { $0.id == id }
        library = updated
        pins[id] = nil
        paths[id] = nil
        if selection == id { selection = nil }
    }

    func saveComputer(_ computer: Computer) {
        guard computer.valid, computer.id != deletingDevice else { return }
        if library.computer(computer.id) != nil {
            if library.computer(computer.id)?.addresses != computer.addresses {
                paths[computer.id] = nil
                #if os(macOS)
                relayTargets[computer.id] = nil
                #endif
            }
            library.update(computer.id) {
                $0.name = computer.name
                $0.nickname = computer.nickname
                $0.kind = computer.kind
                $0.addresses = computer.addresses
            }
        } else {
            library.computers.append(computer)
        }
        selection = computer.id
        codeAttempt = nil
        navigate(.all)
    }

    func filtered(_ computers: [Computer]) -> [Computer] {
        guard !search.isEmpty else { return computers }
        return computers.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.displayName.localizedCaseInsensitiveContains(search) ||
            $0.addresses.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    func connectionProblem(_ id: UUID) -> Problem? {
        guard library.roles.controller else { return .chooseController }
        guard demo else { return storageError ? .secureStore : nil }
        guard let path = paths[id] else { return .pairFirst }
        guard case .available = path else { return .unreachable }
        return nil
    }

    func connect(_ id: UUID) {
        guard !accessLocked, pendingSwitch == nil, !pairingByCode, !reviewingIdentity, deletingDevice == nil,
              let computer = library.computer(id) else { return }
        session.blur()
        if let current = session.target {
            if current == id {
                selection = id
                openSession()
            } else if let stream = session.key {
                pendingSwitch = SwitchRequest(stream: stream, target: computer, pin: pins[id])
            }
            return
        }
        selection = id
        if let problem = connectionProblem(id) { session.finish(nil, reason: problem); return }
        let recovery = session.recovery?.target == id ? session.recovery : nil
        guard let key = session.begin(id, preferences: computer.picture ?? library.defaults) else { return }
        if !demo {
            startViewer(computer, token: key, port: recovery?.port ?? Packet.port, recovering: recovery)
            return
        }
        if waitInDemo { session.waitForApproval(key) } else { deliverDemoFrame() }
    }

    func deliverDemoFrame() {
        guard demo, let key = session.key, let computer = library.computer(session.target) else { return }
        if session.phase == .paused || session.phase == .revoked {
            session.invalidate(key, reason: .reconnecting)
        }
        guard let stream = session.key else { return }
        guard let image = DemoDesktop.render(for: computer, resolution: session.picture.requested.resolution) else {
            disconnect(.rendering)
            return
        }
        if session.receive(image, token: stream, identityVerified: true, inputAllowed: false) {
            library.update(computer.id) { $0.lastUsed = Date() }
            confirmDemoPicture(session.picture.requested, reuseFrame: true)
            openSession()
        }
    }

    func applyDemoPicture(_ value: Picture) {
        confirmDemoPicture(value, reuseFrame: value.resolution == session.picture.requested.resolution)
    }

    private func confirmDemoPicture(_ value: Picture, reuseFrame: Bool) {
        guard demo, let computer = library.computer(session.target),
              let key = session.key, let request = session.changePicture(value, for: key) else { return }
        if !reuseFrame {
            guard let frame = DemoDesktop.render(for: computer, resolution: value.resolution) else {
                session.resolvePicture(request, for: key, result: nil)
                return
            }
            _ = session.receive(frame, token: key, identityVerified: true, inputAllowed: false)
        }
        let choices = PictureCapabilities.demo
        session.resolvePicture(request, for: key, result: choices.select(choices.controllerRequest(value)))
    }

    func cancelSwitch(_ request: SwitchRequest) {
        if pendingSwitch?.id == request.id { pendingSwitch = nil }
    }

    func confirmSwitch(_ request: SwitchRequest) {
        guard !accessLocked, pendingSwitch?.id == request.id else { return }
        pendingSwitch = nil
        let id = request.target.id
        guard session.key == request.stream, session.target != id, !pairingByCode, !reviewingIdentity,
              library.computer(id) == request.target, pins[id] == request.pin, connectionProblem(id) == nil else { return }
        disconnect()
        connect(id)
    }

    func stopViewer() {
        pendingSwitch = nil
        clipboardMarker = nil
        viewer?.stop()
        viewer = nil
        session.onBlur = nil
        pairing = nil
        endpoint = nil
        viaBridge = nil
        firstFrameMS = nil
        pictureOpen = false
        if panel == .pairing || panel == .keyboard || panel == .files { panel = nil }
        #if os(iOS)
        if panel == .voice { panel = nil }
        #endif
    }

    func disconnect(_ reason: Problem = .ended, recovery: SessionRecovery? = nil) {
        stopViewer()
        if let target = session.target, !demo {
            if reason != .ended, reason != .cancelled, library.computer(target) != nil {
                recordPath(.failed(reason), for: target)
            } else {
                paths[target] = nil
            }
        }
        session.finish(session.key, reason: reason)
        session.recovery = recovery
        showCanvas = false
        drawerOpen = false
    }

    func shutdown() {
        codeAttempt?.result.cancel()
        codeAttempt = nil
        pathUpdates?.cancel()
        invalidatePaths()
        tailnet.suspend()
        disconnect()
        session.showPreview(false)
        #if os(macOS)
        invitation.stop()
        service?.shutdown()
        service = nil
        #endif
        host.guests.removeAll()
        host.accepting = false
    }
}
