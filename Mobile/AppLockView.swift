import LocalAuthentication
import Observation
import SwiftUI

extension ControllerStore {
    static let shared = makeController()

    private static func saveLock(_ enabled: Bool) async throws {
        // Redact the shared catalog before the enabled flag can survive an interruption.
        if enabled {
            guard await FommiWidgets.sync(from: shared.model, appLockEnabled: true) else {
                throw AppLock.Issue.storage
            }
        }
        try await DeviceKeychain.shared.setAppLockEnabled(enabled)
    }

    private static func makeController() -> ControllerStore {
        let lock = AppLock(
            read: { try await DeviceKeychain.shared.appLockEnabled() },
            write: saveLock,
            authenticate: { try await DeviceAuthentication().verify($0) }
        )
        let model = CommandLine.arguments.contains("--demo") ? Workspace(demoAt: .now) : Workspace()
        return ControllerStore(model: model, appLock: lock)
    }
}

@MainActor
private final class DeviceAuthentication {
    private let context = LAContext()

    func verify(_ purpose: AppLock.Purpose) async throws {
        let reason = switch purpose {
        case .unlock: L("Unlock Fommi")
        case .change(true): L("Turn on App Lock for Fommi")
        case .change(false): L("Turn off App Lock for Fommi")
        }
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            throw AppLock.Issue.unavailable
        }
        do {
            let success = try await withTaskCancellationHandler {
                try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            } onCancel: {
                Task { @MainActor in self.context.invalidate() }
            }
            guard success else { throw AppLock.Issue.failed }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel: throw AppLock.Issue.cancelled
            case .authenticationFailed: throw AppLock.Issue.failed
            default: throw AppLock.Issue.unavailable
            }
        } catch { throw AppLock.Issue.failed }
    }
}

private extension AppLock.Issue {
    var message: String {
        switch self {
        case .cancelled: L("Authentication cancelled.")
        case .failed: L("Authentication failed. Try again.")
        case .unavailable: L("Authentication unavailable. Check your device passcode and biometric settings, then try again.")
        case .storage: L("Couldn’t access App Lock in Keychain. Unlock your device and try again.")
        }
    }
}

struct AppLockSetting: View {
    let lock: AppLock
    @Environment(\.controllerID) private var window

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { lock.enabled == true }, set: { value in
                if let window { ControllerStore.shared.changeAppLock(to: value, in: window) }
            })) {
                SettingLabel(title: L("App Lock"), icon: "lock.shield")
            }
            .disabled(lock.operation != nil)
            .accessibilityIdentifier("settings.appLock")
        } header: {
            Text(L("Privacy"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Use Face ID, Touch ID or your device passcode when you open Fommi or return from the background."))
                if let issue = lock.issue {
                    Text(issue.message).fontWeight(.medium).foregroundStyle(.primary)
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct AppLockScreen: View {
    let lock: AppLock
    let demo: Bool
    @ScaledMetric private var size: CGFloat = 88

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Mascot(size: min(size, 120))
                if demo { DemoTag() }
                if lock.enabled != nil || lock.issue != nil {
                    Text(L("Fommi is locked"))
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                }
                if let issue = lock.issue {
                    Text(issue.message).foregroundStyle(.secondary)
                }
                if lock.operation != nil || (lock.enabled == nil && lock.issue == nil) {
                    ProgressView().accessibilityLabel(L("App Lock"))
                } else {
                    Button(action: lock.unlock) {
                        Label(lock.issue == nil ? L("Unlock Fommi") : L("Try again"), systemImage: "lock.open")
                    }.buttonStyle(PrimaryButton()).accessibilityIdentifier("appLock.unlock")
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360).padding(28).frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .background(Mist())
    }
}

// A SwiftUI overlay sits below sheets, scanners and alerts. Cover the whole scene before snapshotting.
struct ScenePrivacy: UIViewRepresentable {
    let id: UUID
    let concealed: Bool

    final class Anchor: UIView {
        var id: UUID?
        private weak var scene: UIWindowScene?
        private var shield: UIWindow?
        private var concealed = false
        private var waitingForLockScreen = false

        func rendered(concealed: Bool) {
            self.concealed = concealed
            if waitingForLockScreen && (concealed || !ControllerStore.shared.model.accessLocked) { hide() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let next = window?.windowScene, scene !== next else { return }
            detach()
            scene = next
            for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification,
                         UIScene.didActivateNotification, UIScene.didDisconnectNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(update(_:)), name: name, object: next)
            }
        }

        @objc private func update(_ notification: Notification) {
            guard let id, let scene else { return }
            let store = ControllerStore.shared
            if notification.name == UIScene.didActivateNotification {
                store.update(id, phase: .active)
                ExternalDisplay.shared.refresh()
                // The scene can wake before SwiftUI has removed the last controller frame.
                guard shield != nil, store.model.accessLocked, !concealed else { hide(); return }
                waitingForLockScreen = true
                // A fast unlock can coalesce both SwiftUI updates into the same frame.
                withObservationTracking {
                    _ = store.model.accessLocked
                } onChange: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.waitingForLockScreen, !ControllerStore.shared.model.accessLocked else { return }
                        self.hide()
                    }
                }
                return
            }
            waitingForLockScreen = false
            if notification.name == UIScene.didDisconnectNotification {
                if store.inputOwner == id { WidgetRequest.shared.route = nil }
                store.update(id, phase: .background, disappearing: true)
                ExternalDisplay.shared.refresh()
                detach()
                return
            }
            if shield == nil, let lock = store.model.appLock,
               lock.protectsPrivacy || lock.operation != nil || store.model.codeAttempt != nil {
                let cover = UIWindow(windowScene: scene)
                cover.windowLevel = .alert + 1
                cover.backgroundColor = .systemBackground
                cover.accessibilityViewIsModal = true
                cover.rootViewController = UIHostingController(rootView: ZStack { Mist(); Mascot(size: 76) }
                    .preferredColorScheme(store.model.appearance.scheme))
                cover.isHidden = false
                shield = cover
            }
            let background = notification.name == UIScene.didEnterBackgroundNotification
            if background && store.inputOwner == id { WidgetRequest.shared.route = nil }
            store.update(id, phase: background ? .background : .inactive)
            ExternalDisplay.shared.refresh()
        }

        private func hide() {
            waitingForLockScreen = false
            shield?.isHidden = true
            shield?.windowScene = nil
            shield = nil
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            hide()
            scene = nil
        }
    }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.id = id
        return view
    }
    func updateUIView(_ view: Anchor, context: Context) { view.rendered(concealed: concealed) }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }
}
