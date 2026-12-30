import AppKit
import CoreGraphics

enum MacPermissions {
    static func preflight(_ capability: Capability) -> Access {
        switch capability {
        case .screen: CGPreflightScreenCaptureAccess() ? .available : .unknown
        case .input: CGPreflightPostEventAccess() ? .available : .unknown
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

    @MainActor static func open(_ capability: Capability) -> Bool {
        let suffix: String
        switch capability {
        case .screen: suffix = "?Privacy_ScreenCapture"
        case .input where ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27:
            suffix = "?Privacy_Accessibility"
        default: suffix = ""
        }
        let settings = "x-apple.systempreferences:com.apple.preference.security"
        if let link = URL(string: settings + suffix), NSWorkspace.shared.open(link) { return true }
        guard let system = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")
        else { return false }
        return NSWorkspace.shared.open(system)
    }
}

extension Workspace {
    func recheck(_ capability: Capability? = nil) {
        guard !demo else { return }
        for item in capability.map({ [$0] }) ?? library.roles.permissions {
            host.permissions[item] = MacPermissions.preflight(item)
        }
        service?.permissionChanged()
    }

    var sharingStatus: String {
        if !host.guests.isEmpty { return String(format: L("%d connected"), host.guests.count) }
        if demo && host.accepting { return L("Demo sharing") }
        if host.accepting { return L("Waiting for requests") }
        if startingHost { return L("Starting…") }
        if library.roles.host && host.permissions[.screen] != .available { return L("Setup needed") }
        return L("Sharing off")
    }
}
