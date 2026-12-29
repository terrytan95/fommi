import Foundation

extension DeviceKind {
    var title: String {
        switch self {
        case .mini: L("Mac mini")
        case .pc: L("Windows PC")
        case .laptop: L("Notebook")
        case .desktop: L("Desktop")
        }
    }
}

extension SectionID {
    var title: String {
        switch self {
        case .recent: L("Recent")
        case .all: L("All computers")
        case .favorites: L("Favorites")
        case .settings: L("Settings")
        }
    }

    var symbol: String {
        switch self {
        case .recent: "clock"
        case .all: "desktopcomputer"
        case .favorites: "star"
        case .settings: "gearshape"
        }
    }
}

extension Route {
    var title: String {
        switch self {
        case .lan: L("Local network")
        case .tailscale: "Tailscale"
        case .subnetRouter: L("Subnet router")
        }
    }
}

extension Phase {
    var title: String {
        switch self {
        case .idle: L("Not connected")
        case .connecting: L("Connecting…")
        case .waiting: L("Waiting for approval")
        case .connected: L("Connected")
        case .reconnecting: L("Reconnecting…")
        case .revoked: L("Sharing stopped")
        case .paused: L("Picture paused")
        case .disconnecting: L("Disconnecting…")
        case .failed: L("Connection failed")
        }
    }
}

extension Problem {
    var message: String {
        switch self {
        case .engineMissing: L("This build cannot pair or connect. You can save a computer or try Demo.")
        case .chooseController: L("Turn on “Control other computers” in Settings first.")
        case .pairFirst: L("This computer is unpaired. Pairing is unavailable in this build.")
        case .unreachable: L("Not reachable. Check the address and network before retrying.")
        case .ended: L("Session ended.")
        case .cancelled: L("Connection cancelled.")
        case .lost: L("Session lost. Check the network and try again.")
        case .rendering: L("Couldn’t draw the demo frame. Reopen Demo to try again.")
        }
    }
}

extension Access {
    var title: String {
        switch self {
        case .unchecked: L("Not checked")
        case .waiting: L("Waiting for permission")
        case .checking: L("Checking…")
        case .available: L("Preflight passed")
        case .denied: L("Not allowed yet")
        case .limited: L("Limited access")
        case .askEachTime: L("Ask every time")
        case .restricted: L("Managed or restricted")
        case .unknown: L("Couldn’t verify")
        }
    }
}

extension Capability {
    var title: String {
        switch self {
        case .screen: L("Share this Mac’s screen")
        case .input: L("Allow remote input")
        case .localNetwork: L("Local network discovery")
        case .monitor: L("Input Monitoring")
        }
    }
    var icon: String {
        switch self {
        case .screen: "display"
        case .input: "cursorarrow"
        case .localNetwork: "network"
        case .monitor: "keyboard"
        }
    }
}

extension Picture.Resolution {
    var title: String {
        switch self {
        case .auto: L("Auto")
        case .hd: "1280 × 720"
        case .fullHD: "1920 × 1080"
        case .qhd: "2560 × 1440"
        }
    }
}

extension Picture.Rate {
    var title: String { self == .auto ? L("Auto") : String(format: L("%d fps"), rawValue) }
}

extension Workspace {
    func status(_ computer: Computer) -> (symbol: String, text: String, available: Bool) {
        if session.target == computer.id {
            return ("rectangle.connected.to.line.below", session.phase.title, session.phase == .connected)
        }
        switch paths[computer.id] {
        case .available(let route, _):
            return (route == .lan ? "wifi" : "point.3.connected.trianglepath.dotted", route.title, true)
        case .unreachable: return ("link.badge.plus", L("Not reachable"), false)
        case .checking: return ("hourglass", L("Checking…"), false)
        default: return ("questionmark.circle", L("Unpaired · Status unknown"), false)
        }
    }

    func connectLabel(_ id: UUID) -> String {
        guard session.target == id else { return L("Connect") }
        return session.established ? L("Open session") : L("Cancel")
    }

    func performPrimary(_ id: UUID) {
        if session.pending == id { disconnect(.cancelled) } else { connect(id) }
    }

    func lastUsed(_ computer: Computer) -> String {
        if session.target == computer.id && session.established { return session.phase.title }
        guard let date = computer.lastUsed else { return L("Never") }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}
