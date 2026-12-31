import AppKit
import ApplicationServices
import CoreGraphics

enum MacPermissions {
    // macOS can recognize the Accessibility grant before this process can post events.
    static func inputAccess(canPost: Bool, trusted: @autoclosure () -> Bool) -> Access {
        if canPost { return .available }
        return trusted() ? .limited : .unknown
    }

    static func preflight(_ capability: Capability) -> Access {
        switch capability {
        case .screen: CGPreflightScreenCaptureAccess() ? .available : .unknown
        case .input: inputAccess(canPost: CGPreflightPostEventAccess(), trusted: AXIsProcessTrusted())
        case .localNetwork, .monitor: .unchecked
        }
    }

    static func path(_ capability: Capability, version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        let root = L("System Settings → Privacy & Security")
        let pane: String
        switch capability {
        case .input:
            if version.majorVersion > 27 || (version.majorVersion == 27 && version.minorVersion >= 3) {
                pane = L("System & App Protection Override")
            } else if version.majorVersion >= 27 {
                pane = L("Device Control and Data Access")
            } else {
                pane = L("Accessibility")
            }
        case .screen: pane = L("Screen & System Audio Recording")
        case .localNetwork: pane = L("Local Network")
        case .monitor: pane = L("Input Monitoring")
        }
        return root + " → " + pane
    }

    static var applicationURL: URL? {
        let url = Bundle.main.bundleURL.standardizedFileURL
        guard url.isFileURL, url.lastPathComponent == "Fommi.app",
              Bundle(url: url)?.bundleIdentifier == "dev.terrytan.Fommi",
              let executable = Bundle.main.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return url
    }

    enum Feedback {
        case settings, manual, verify, restart, restartFailed

        var message: String {
            switch self {
            case .settings:
                L("In System Settings, select Fommi or use + to add it. Return here and click Check again.")
            case .manual:
                L("Open System Settings manually and follow the path above.")
            case .verify:
                L("Access is still unverified. If no prompt appears, open System Settings and select Fommi.")
            case .restart:
                L("Restart Fommi after granting access. If input stays inactive, check the allowed apps and use Show Fommi in Finder to confirm this copy.")
            case .restartFailed:
                L("Fommi couldn’t restart. Quit and reopen this copy, then check remote input again.")
            }
        }
    }

    @MainActor static func prompt(_ capability: Capability) -> Bool {
        switch capability {
        case .input: CGRequestPostEventAccess()
        case .screen: CGRequestScreenCaptureAccess()
        case .monitor, .localNetwork: false
        }
    }

    static func settingsURL(_ capability: Capability) -> URL? {
        let pane: String
        switch capability {
        // The URL identifier is independent of the pane's displayed name.
        case .input: pane = "Privacy_Accessibility"
        case .screen: pane = "Privacy_ScreenCapture"
        case .monitor, .localNetwork: return nil
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)
    }

    @MainActor static func open(_ capability: Capability) -> Feedback {
        if let url = settingsURL(capability), NSWorkspace.shared.open(url) { return .settings }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(app)
        }
        return .manual
    }

    @MainActor static func afterPrompt(_ capability: Capability) -> Feedback {
        // Leave a system dialog or another app in front. Screen capture has its own consent flow.
        guard capability == .input, NSApp?.isActive == true, NSApp.modalWindow == nil else { return .verify }
        return open(capability)
    }
}

extension Workspace {
    func requestAccess(_ capability: Capability,
                       prompt: @MainActor (Capability) -> Bool = { MacPermissions.prompt($0) },
                       check: (Capability) -> Access = MacPermissions.preflight,
                       fallback: @MainActor (Capability) -> MacPermissions.Feedback = { MacPermissions.afterPrompt($0) }
    ) -> MacPermissions.Feedback? {
        guard !demo, library.roles.permissions.contains(capability) else { return nil }
        let accepted = prompt(capability)
        recheck(capability, using: check)
        guard host.permissions[capability] != .available,
              !(capability == .input && host.permissions[capability] == .limited) else { return nil }
        return accepted ? .verify : fallback(capability)
    }

    func recheck(_ capability: Capability? = nil, using check: (Capability) -> Access = MacPermissions.preflight) {
        guard !demo else { return }
        for item in capability.map({ [$0] }) ?? library.roles.permissions {
            host.permissions[item] = check(item)
        }
        service?.permissionChanged()
    }

    func permissionStatus(_ capability: Capability) -> String {
        let access = host.permissions[capability] ?? .unchecked
        if capability == .input && access == .limited { return L("Mac access recognized · Input inactive") }
        if capability == .input && access == .unknown { return L("Remote input inactive") }
        return access.title
    }

    var canRestartForInput: Bool {
        guard !demo, !storageError, library.roles.host, !needsQuitConfirmation, !host.accepting,
              !startingHost, incoming == nil, !pairingByCode, host.permissions[.input] != .available else { return false }
        return panel == .permission(.input) || (panel == nil && setup == .permission(.input))
    }

    func restoreInputReview() {
        guard !demo, library.roles.host else { return }
        if setup != nil { setup = .permission(.input) }
        else { navigate(.settings); panel = .permission(.input) }
    }

    var sharingStatus: String {
        if !host.guests.isEmpty { return String(format: L("%d connected"), host.guests.count) }
        if demo && host.accepting { return L("Demo sharing") }
        if host.accepting { return L("Waiting for requests") }
        if host.accountOnly { return L("My Tailscale devices only") }
        if startingHost { return L("Starting…") }
        if library.roles.host && host.permissions[.screen] != .available { return L("Setup needed") }
        return L("Sharing off")
    }
}
