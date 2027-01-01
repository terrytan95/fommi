import AppKit
import Observation

@MainActor @Observable
final class SoftwareUpdates {
    static let interval = Duration.seconds(2 * 60 * 60)
    let installed: UInt16?
    private let defaults: UserDefaults
    private let fetch: @Sendable (UInt16) async throws -> UpdatePackage?
    private let retrieve: @Sendable (UpdatePackage) async throws -> UpdatePackage.Image
    private var timer: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private(set) var package: UpdatePackage?
    private var image: UpdatePackage.Image?
    private var dismissed: String?
    private(set) var checked: Date?
    private(set) var message: String?
    private enum Phase { case checking, downloading, installing }
    private var phase: Phase?
    var activity: String? {
        switch phase {
        case .checking: L("Checking for updates…")
        case .downloading: L("Downloading update…")
        case .installing: L("Preparing update…")
        case nil: nil
        }
    }
    var installing: Bool { phase == .installing }
    var reveal = false
    var ready: Bool { image != nil }
    var showCard: Bool { package?.version != nil && package?.version != dismissed }
    var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: "updates.automatic")
            if automatic { check() }
        }
    }

    init(defaults: UserDefaults = .standard,
         installed: UInt16? = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap(DesktopUpdates.patch),
         retrieve: @escaping @Sendable (UpdatePackage) async throws -> UpdatePackage.Image = { try await $0.download() },
         fetch: @escaping @Sendable (UInt16) async throws -> UpdatePackage? = { try await UpdatePackage.latest(installed: $0) }) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        self.retrieve = retrieve
        automatic = defaults.bool(forKey: "updates.automatic")
        dismissed = defaults.string(forKey: "updates.dismissed")
    }

    func dismiss() {
        dismissed = package?.version
        defaults.set(dismissed, forKey: "updates.dismissed")
    }

    func start() {
        guard timer == nil else { return }
        let finishing = operation
        timer = Task { [weak self] in
            await finishing?.value
            while !Task.isCancelled {
                guard let self else { return }
                self.check()
                do { try await Task.sleep(for: Self.interval) } catch { return }
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        operation?.cancel()
    }

    @discardableResult
    func check() -> Task<Void, Never>? {
        guard let installed, phase == nil else { return nil }
        return begin(.checking) {
            let latest = try await self.fetch(installed)
            try Task.checkCancellation()
            self.checked = .now
            if latest != self.package {
                self.image = nil
                self.package = latest
            }
            if self.automatic, let latest, !self.ready { try await self.download(latest) }
        }
    }

    private func download(_ package: UpdatePackage) async throws {
        phase = .downloading
        let download = try await retrieve(package)
        try Task.checkCancellation()
        image = download
    }

    func perform(canRestart: @escaping @MainActor () -> Bool) {
        guard let package, let installed, phase == nil else { return }
        guard let image else {
            begin(.downloading) { try await self.download(package) }
            return
        }
        begin(.installing) {
            guard canRestart(), let app = MacPermissions.applicationURL,
                  app.resolvingSymlinksInPath() == app else { throw UpdatePackage.Failure.install }
            let current = try await self.fetch(installed)
            guard current == package else {
                self.image = nil
                self.package = current
                throw UpdatePackage.Failure.invalid
            }
            try Task.checkCancellation()
            let staged = try await package.stage(image, beside: app)
            try Self.install(staged, at: app, canRestart: canRestart)
            image.remove()
            self.image = nil
            self.phase = nil
            NSApp.terminate(nil)
        }
    }

    // Complete cleanup in this scope, before terminate can exit the process.
    private static func install(_ staged: URL, at app: URL, canRestart: () -> Bool) throws {
        var preserve = false
        defer {
            if !preserve { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        }
        try Task.checkCancellation()
        guard canRestart() else { throw UpdatePackage.Failure.install }
        try replace(app, with: staged, preserve: &preserve) {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-n", app.path]
            try open.run()
            open.waitUntilExit()
            guard open.terminationStatus == 0 else { throw UpdatePackage.Failure.install }
        }
    }

    // Keep the old bundle at the staging path until Launch Services accepts the new one.
    static func replace(_ app: URL, with staged: URL, preserve: inout Bool, launch: () throws -> Void) throws {
        guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdatePackage.Failure.install }
        do {
            try launch()
        } catch {
            if renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) != 0 {
                preserve = true
                NSWorkspace.shared.activateFileViewerSelecting([staged])
            }
            throw UpdatePackage.Failure.install
        }
    }

    @discardableResult
    private func begin(_ status: Phase, work: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        message = nil
        phase = status
        let task = Task<Void, Never> {
            defer { phase = nil; operation = nil }
            do { try Task.checkCancellation(); try await work() }
            catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch UpdatePackage.Failure.invalid {
                message = L("Couldn’t verify this update. Check again or open GitHub Releases.")
            } catch {
                message = phase == .installing && !(error is URLError)
                    ? L("Couldn’t install the update. Check access or use the installer on GitHub.")
                    : L("Couldn’t reach GitHub Releases. Check your connection or try again later.")
            }
        }
        operation = task
        return task
    }
}
