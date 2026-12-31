import Foundation
import Network

enum TailnetError: Error {
    case client, signedOut, changed, credentials, denied, throttled, network, invalid, keychain
    case reauthenticate, awaitingApproval, authorizationFailed
}

struct TailnetDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let os: String
    let owner: String
    let addresses: [String]
    let online: Bool?
    let authorized: Bool?
    let isLocal: Bool

    var desktop: DeviceKind? {
        switch os.lowercased() {
        case "macos", "darwin", "mac os x": .desktop
        case "windows": .pc
        default: nil
        }
    }

    var endpoint: String? {
        guard !isLocal, desktop != nil, online != false, authorized != false, addresses.count <= 8 else { return nil }
        return addresses.first
    }

    // Accept only Tailscale node literals. Never resolve directory names or try subnet routes.
    static func address(_ raw: String) -> String? {
        guard !raw.contains("%"), raw.utf8.count < 48 else { return nil }
        if let ip = IPv4Address(raw) {
            let bytes = ip.rawValue
            guard bytes[0] == 100, (64...127).contains(bytes[1]), ip.debugDescription != "100.100.100.100" else {
                return nil
            }
            return ip.debugDescription
        }
        guard let ip = IPv6Address(raw), ip.rawValue.starts(with: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]),
              ip.debugDescription != "fd7a:115c:a1e0::53" else { return nil }
        return ip.debugDescription
    }
}

struct TailnetSnapshot: Sendable {
    let binding: String
    let account: String
    let devices: [TailnetDevice]
    var isLocal: Bool { binding.hasPrefix("local:") }
    var isEmbedded: Bool { binding.hasPrefix("embedded:") }

    private static func label(_ raw: String?) -> String {
        guard let raw else { return "" }
        let safe = raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !$0.properties.isBidiControl
        }
        return String(String.UnicodeScalarView(safe).prefix(128)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func node(id: String, hostname: String?, dns: String?, os: String?, owner: String?,
                             addresses: [String]?, online: Bool?, authorized: Bool?, local: Bool = false) throws -> TailnetDevice {
        guard !id.isEmpty, id.utf8.count <= 128, id == label(id) else { throw TailnetError.invalid }
        let host = label(hostname)
        let domain = label(dns).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        var seen = Set<String>()
        let valid = (addresses ?? []).compactMap(TailnetDevice.address).filter { seen.insert($0).inserted }
        let ordered = valid.filter { !$0.contains(":") } + valid.filter { $0.contains(":") }
        return TailnetDevice(id: id, name: host.isEmpty ? (domain.isEmpty ? id : domain) : host,
                             os: label(os), owner: label(owner), addresses: ordered, online: online,
                             authorized: authorized, isLocal: local)
    }

    private init(binding: String, account: String, devices: [TailnetDevice]) throws {
        guard Set(devices.map(\.id)).count == devices.count else { throw TailnetError.invalid }
        self.binding = binding
        self.account = account
        self.devices = devices.sorted {
            if $0.isLocal != $1.isLocal { return $0.isLocal }
            let compare = $0.name.localizedStandardCompare($1.name)
            return compare == .orderedSame ? $0.id < $1.id : compare == .orderedAscending
        }
    }

    // Decode only the fields we display. In particular, never persist a CLI response.
    static func client(_ data: Data, embedded: Bool = false) throws -> Self {
        struct Network: Decodable { let StableID: String?; let Name: String? }
        struct User: Decodable { let LoginName: String? }
        struct Node: Decodable {
            let ID: String
            let HostName, DNSName, OS: String?
            let UserID: UInt64?
            let TailscaleIPs: [String]?
            let Online: Bool?
        }
        struct Status: Decodable {
            let BackendState: String
            let CurrentTailnet: Network?
            let User: [String: User]?
            let Peer: [String: Node]?
            let local: Node?
            enum CodingKeys: String, CodingKey {
                case BackendState, CurrentTailnet, User, Peer
                case local = "Self"
            }
        }
        let status = try JSONDecoder().decode(Status.self, from: data)
        guard status.BackendState == "Running", let local = status.local,
              let net = status.CurrentTailnet, let id = net.StableID, !id.isEmpty,
              let user = local.UserID, user > 0 else { throw TailnetError.signedOut }
        let users = status.User ?? [:]
        let login = label(users[String(user)]?.LoginName)
        let network = label(net.Name)
        let profile = [login, login.caseInsensitiveCompare(network) == .orderedSame ? "" : network]
            .filter { !$0.isEmpty }
        let nodes = [local] + Array((status.Peer ?? [:]).values)
        let devices = try nodes.map { item in
            try node(id: item.ID, hostname: item.HostName, dns: item.DNSName, os: item.OS,
                     owner: item.UserID.flatMap { users[String($0)]?.LoginName }, addresses: item.TailscaleIPs,
                     online: item.Online, authorized: nil, local: item.ID == local.ID)
        }
        let binding = embedded ? "embedded:\(id):\(user):\(local.ID)" : "local:\(id):\(user)"
        return try Self(binding: binding, account: profile.joined(separator: " · "), devices: devices)
    }

    static func api(_ data: Data, clientID: String) throws -> Self {
        struct Node: Decodable {
            let id, nodeId, hostname, name, os, user: String?
            let addresses: [String]?
            let connectedToControl, authorized: Bool?
        }
        struct List: Decodable { let devices: [Node]; let nextPageToken: String? }
        let response = try JSONDecoder().decode(List.self, from: data)
        guard response.nextPageToken?.isEmpty != false else { throw TailnetError.invalid }
        let devices = try response.devices.map { item in
            try node(id: item.nodeId ?? item.id ?? "", hostname: item.hostname, dns: item.name, os: item.os,
                     owner: item.user, addresses: item.addresses, online: item.connectedToControl,
                     authorized: item.authorized)
        }
        return try Self(binding: "oauth:\(clientID)", account: "OAuth · \(clientID.suffix(6))", devices: devices)
    }
}
