import AppKit
import IOKit.pwr_mgt
import Observation

enum SharingInterruption {
    case displaySleep, systemSleep, lock, userSwitch

    static let screenLocked = Notification.Name("com.apple.screenIsLocked")

    init?(_ event: Notification.Name) {
        switch event {
        case NSWorkspace.screensDidSleepNotification: self = .displaySleep
        case NSWorkspace.willSleepNotification: self = .systemSleep
        case Self.screenLocked: self = .lock
        case NSWorkspace.sessionDidResignActiveNotification: self = .userSwitch
        default: return nil
        }
    }

    var message: String {
        switch self {
        case .displaySleep: L("Sharing stopped when the display turned off.")
        case .systemSleep: L("Sharing stopped when this Mac went to sleep.")
        case .lock: L("Sharing stopped when this Mac locked.")
        case .userSwitch: L("Sharing stopped when your session became inactive.")
        }
    }
}

extension Workspace {
    func hideCode() {
        if panel == .pairingCode || panel == .controlCode || pairingByCode { panel = nil }
    }

    func suspendSessions(for event: Notification.Name) {
        guard !demo, let reason = SharingInterruption(event) else { return }
        if host.listening || startingHost || !host.guests.isEmpty { sharingInterruption = reason }
        hideCode()
        stopSharing()
        if session.target != nil { disconnect() }
    }
}

@MainActor @Observable
final class SharingPower {
    private var release: (() -> Void)?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    private(set) var unavailable = false
    var active: Bool { release != nil }

    // Preventing idle display sleep also prevents idle system sleep, without waking the Mac.
    static func preventIdleSleep() -> (() -> Void)? {
        var id = IOPMAssertionID()
        guard IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Fommi screen sharing" as CFString, &id) == kIOReturnSuccess
        else { return nil }
        return { IOPMAssertionRelease(id) }
    }

    func start(for service: HostService, acquire: () -> (() -> Void)?) {
        guard !active else { return }
        release = acquire()
        unavailable = !active
        guard active else { return }
        // A waiting listener has no frame or input traffic to trigger permission checks.
        monitor = Task { [weak service] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let service, !Task.isCancelled else { return }
                service.permissionChanged()
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        release?()
        release = nil
        unavailable = false
    }

    isolated deinit { stop() }
}
