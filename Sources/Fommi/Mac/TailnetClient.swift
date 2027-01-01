import AppKit
import Network
import Security

enum TailnetClient {
    // The signed desktop app ships its own CLI. Never search PATH or execute a user-provided path.
    private static let appURL = URL(fileURLWithPath: "/Applications/Tailscale.app", isDirectory: true)

    private static func verifiedExecutable() throws -> URL {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"W5364U7YZB\" and " +
            "(identifier \"io.tailscale.ipn.macsys\" or identifier \"io.tailscale.ipn.macos\")"
        guard let url = Bundle(url: appURL)?.executableURL,
              url.resolvingSymlinksInPath().path == appURL.path + "/Contents/MacOS/Tailscale",
              SecStaticCodeCreateWithPath(appURL as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw TailnetError.client }
        return url
    }

    @MainActor static func signIn() async throws {
        _ = try await Task.detached { try verifiedExecutable() }.value
        try Task.checkCancellation()
        _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: .init())
    }

    static func directory() async throws -> TailnetSnapshot {
        try await TailnetSnapshot.client(run(["status", "--json"]))
    }

    static func localAddresses(_ snapshot: TailnetSnapshot, binding: String?) throws -> [String] {
        guard snapshot.isLocal, snapshot.binding == binding,
              let device = snapshot.devices.first(where: \.isLocal),
              !device.addresses.isEmpty else { throw Problem.cannotListen }
        return device.addresses
    }

    @MainActor static func owns(_ link: Link, binding: String) async -> Bool {
        guard binding.hasPrefix("local:"), link.circuit == nil,
              let path = link.connection.currentPath,
              let local = Link.address(path.localEndpoint), TailnetDevice.address(local) != nil,
              let remote = link.selectedAddress, TailnetDevice.address(remote) != nil,
              let port = link.selectedPort, port != 0 else { return false }
        let endpoint = remote.contains(":") ? "[\(remote)]:\(port)" : "\(remote):\(port)"
        do {
            let identity = try await run(["whois", "--json", "--proto=tcp", endpoint])
            let current = try await directory()
            return !Task.isCancelled && link.closed == nil && link.connection.currentPath == path &&
                matches(identity, in: current, binding: binding, local: local, remote: remote)
        } catch { return false }
    }

    static func matches(_ identity: Data, in current: TailnetSnapshot, binding: String,
                        local: String, remote: String) -> Bool {
        struct Node: Decodable {
            let StableID: String
            let User: UInt64
            let Key: String
            let Tags: [String]?
            let Online, Expired: Bool?
            let MachineAuthorized: Bool?
            let Addresses: [String]
        }
        struct Profile: Decodable { let ID: UInt64 }
        struct Response: Decodable { let Node: Node; let UserProfile: Profile }
        guard current.isLocal, current.binding == binding,
              current.devices.first(where: \.isLocal)?.addresses.contains(local) == true,
              let peer = current.ownPeer(at: remote),
              let result = try? JSONDecoder().decode(Response.self, from: identity) else { return false }
        let node = result.Node
        // Peer whois on macOS 1.106.7 omits MachineAuthorized. Require the same key in the live
        // WireGuard engine and control-plane map for this TLS connection, even when it is present.
        guard node.Online == true, node.Expired != true, node.MachineAuthorized != false,
              current.activeNodeKeys[peer.id] == node.Key else { return false }
        return node.StableID == peer.id && node.User == result.UserProfile.ID &&
            binding.hasSuffix(":\(node.User)") && node.Tags?.isEmpty != false &&
            node.Addresses.contains(remote + (remote.contains(":") ? "/128" : "/32"))
    }

    @concurrent private static func run(_ arguments: [String]) async throws -> Data {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = try verifiedExecutable()
        process.arguments = arguments
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin", "TAILSCALE_BE_CLI": "1"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 8, execute: stop)
        defer {
            stop.cancel()
            if process.isRunning { process.terminate() }
            try? pipe.fileHandleForReading.close()
        }
        return try await withTaskCancellationHandler {
            var data = Data()
            while let chunk = try pipe.fileHandleForReading.read(upToCount: 65_536), !chunk.isEmpty {
                guard data.count + chunk.count <= 16_777_216 else { throw TailnetError.invalid }
                data.append(chunk)
            }
            process.waitUntilExit()
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else { throw TailnetError.signedOut }
            return data
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
