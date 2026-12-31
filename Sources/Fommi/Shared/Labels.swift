import Foundation
import SwiftUI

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
        case .all: L("All devices")
        case .favorites: L("Favorites")
        case .tailscale: "Tailscale"
        case .settings: L("Settings")
        }
    }

    @ViewBuilder func icon(size: CGFloat) -> some View {
        switch self {
        case .recent: Image(systemName: "clock")
        case .all: Image(systemName: "desktopcomputer")
        case .favorites: Image(systemName: "star")
        case .tailscale: TailscaleMark(size: size)
        case .settings: Image(systemName: "gearshape")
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
    var connectionTitle: String {
        switch self {
        case .nameResolution: L("Name not found")
        case .noRoute: L("No network route")
        case .portClosed: L("Connection refused")
        case .localNetwork: L("Network access blocked")
        case .unreachable: L("No response")
        case .timeout: L("Request timed out")
        case .changedPeer: L("Identity changed")
        case .identity, .duplicatePeer, .sameDevice: L("Check identity")
        case .refused: L("Sharing declined")
        case .busy: L("Host busy")
        case .lost: L("Connection lost")
        default: L("Connection failed")
        }
    }

    var message: String {
        switch self {
        case .cableSimulator: L("USB pairing needs a physical iPhone or iPad connected to the Mac.")
        case .accountUnavailable: L("This build needs shared Keychain signing. Use a USB cable or QR code instead.")
        case .multipleInvitations: L("More than one Mac is inviting you. Leave only the one you want open and try again.")
        case .accountTimeout: L("No invitation arrived. Check that both devices use the same Apple Account and iCloud Keychain.")
        case .fullAddressList: L("This computer already has eight addresses. Remove an unused address and try again.")
        case .invalidCode: L("Invalid or expired pairing code. Show a new code on the computer.")
        case .noLocalAddress: L("Join a local network or Tailscale, then try again.")
        case .identity: L("Couldn’t verify the device certificate. Check both clocks and update Fommi.")
        case .secureStore: L("Couldn’t access pairing data. Unlock the device and check Keychain access.")
        case .changedPeer: L("The certificate has changed. Verify the host before removing its old pairing.")
        case .duplicatePeer: L("This host is already paired. Add the address to its existing record.")
        case .refused: L("The host declined or stopped sharing.")
        case .incompatible: L("Incompatible session data. Check the Fommi version on both devices.")
        case .capture: L("The host could not share the selected display. Check display and screen permissions.")
        case .timeout: L("The request expired. Keep both apps open and confirm on both devices.")
        case .busy: L("The host is handling another request. Try again later.")
        case .localNetwork: L("Local network access is blocked. Check Privacy & Security on this device.")
        case .cannotListen: L("Couldn’t start sharing. Check Local Network access and TCP port 49271.")
        case .pictureUnsupported: L("This host cannot use the saved picture settings. Choose Auto and reconnect.")
        case .sameDevice: L("Choose a different device. Fommi cannot connect to its own identity.")
        case .chooseController: L("Turn on “Control other computers” in Settings first.")
        case .pairFirst: L("Only the built-in sample computers can connect in Demo.")
        case .unreachable: L("No response. Check the host, firewall and network access rules.")
        case .nameResolution: L("Couldn’t resolve the host name. Check DNS or try an IP address.")
        case .portClosed: L("Connection refused. Check Allow new connections and TCP port 49271 on the host.")
        case .noRoute: L("No network route. Check Wi-Fi, Ethernet or your Tailscale subnet route.")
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
        if self == .auto { return L("Auto") }
        let dimensions = "\(Int(box.width)) × \(Int(box.height))"
        switch self {
        case .r854x480: return "480p · " + dimensions
        case .hd: return "720p · " + dimensions
        case .fullHD: return "1080p · " + dimensions
        case .r3840x2160: return "4K · " + dimensions
        default: return dimensions
        }
    }
}

extension Picture.Rate {
    var title: String { self == .auto ? L("Auto") : String(format: L("%d fps"), rawValue) }
}

extension PathStatus.Outcome {
    func guidance(forCheck: Bool) -> String {
        switch self {
        case .replied(true): L("The paired computer replied. Connect to request access.")
        case .replied(false): L("Connect and verify the identity on both devices before approving.")
        case .failed(.refused): L("Ask the host to allow new connections, then try again.")
        case .failed(let problem) where forCheck && [.lost, .timeout, .unreachable].contains(problem):
            L("Open Fommi on the host, allow new connections and check the address.")
        case .failed(let problem): problem.message
        }
    }
}

extension Workspace {
    var connectionNotice: Problem? {
        guard let problem = session.problem, problem != .cancelled, problem != .ended else { return nil }
        if !demo, let id = session.problemTarget, session.recovery?.target != id {
            guard let result = recentPath(id), result.address == nil, result.outcome == .failed(problem) else { return nil }
        }
        return problem
    }

    func noticeText(_ problem: Problem) -> String {
        guard let target = library.computer(session.problemTarget) else { return problem.message }
        return target.displayName + " · " + PathStatus.Outcome.failed(problem).guidance(forCheck: false)
    }

    func status(_ computer: Computer, at now: ContinuousClock.Instant = .now) -> (symbol: String, text: String, available: Bool) {
        if session.target == computer.id {
            if let viaBridge {
                return ("point.3.connected.trianglepath.dotted", session.phase.title + " · " + String(format: L("Via %@"), viaBridge), session.phase == .connected)
            }
            return ("rectangle.connected.to.line.below", session.phase.title, session.phase == .connected)
        }
        switch recentPath(computer.id, at: now)?.outcome {
        case .replied(true): return ("checkmark.shield", L("Fommi verified"), true)
        case .replied(false): return ("questionmark.circle", L("Fommi responded · Verify identity"), false)
        case .failed(let problem): return ("info.circle", problem.connectionTitle, false)
        case nil: break
        }
        switch paths[computer.id] {
        case .available(let route, _) where demo:
            return (route == .lan ? "wifi" : "point.3.connected.trianglepath.dotted", route.title, true)
        case .unreachable where demo: return ("link.badge.plus", L("Not reachable"), false)
        case .probing: return ("hourglass", L("Checking…"), false)
        default:
            if let path = computer.bridge, pins[computer.id] == path.destination,
               pins[path.computer] == path.bridgePin, let bridge = library.computer(path.computer) {
                let route = String(format: path.automatic ? L("Auto via %@") : L("Via %@"), bridge.displayName)
                return ("point.3.connected.trianglepath.dotted", L("Status unknown") + " · " + route, false)
            }
            if pins[computer.id] != nil { return ("lock.shield", L("Paired · Status unknown"), false) }
            return ("questionmark.circle", L("Unpaired · Status unknown"), false)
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
        formatter.locale = language.locale
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}
