import Foundation

protocol TailnetNode: Actor {
    func status() async throws -> Data
    func stop(forget: Bool) throws
    func relay(binding: String, peer: String, address: String, ticket: Data) throws -> UInt16
}

enum NodeStatus {
    case starting, needsLogin(URL?), pendingApproval, ready(TailnetSnapshot)

    static func decode(_ data: Data) throws -> Self {
        struct State: Decodable { let BackendState: String; let AuthURL: String? }
        guard data.count <= 16_777_216, let state = try? JSONDecoder().decode(State.self, from: data) else {
            throw TailnetError.invalid
        }
        switch state.BackendState {
        case "NoState", "Starting": return .starting
        case "NeedsMachineAuth": return .pendingApproval
        case "NeedsLogin":
            guard let raw = state.AuthURL, !raw.isEmpty else { return .needsLogin(nil) }
            // Only hand a Tailscale-hosted device approval URL to the system browser.
            guard raw.utf8.count <= 2048, let parts = URLComponents(string: raw),
                  parts.scheme == "https", parts.host == "login.tailscale.com",
                  parts.port == nil, parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
                  parts.percentEncodedPath.wholeMatch(of: #/\/a\/[a-zA-Z0-9_-]+/#) != nil,
                  let url = parts.url else { throw TailnetError.authorizationFailed }
            return .needsLogin(url)
        case "Running": return .ready(try TailnetSnapshot.client(data, embedded: true))
        default: throw TailnetError.reauthenticate
        }
    }
}

struct TailnetRoute: Sendable, Equatable {
    let binding: String
    let peer: String
    let address: String
}

#if os(iOS)
import UIKit

actor MobileTailnet: TailnetNode {
    @MainActor static let shared = MobileTailnet(tablet: UIDevice.current.userInterfaceIdiom == .pad)
    private let hostname: String
    init(tablet: Bool) { hostname = tablet ? "fommi-ipad" : "fommi-iphone" }

    func status() async throws -> Data {
        try Task.checkCancellation()
        let path = URL.cachesDirectory.appending(path: "FommiTailnet", directoryHint: .isDirectory)
        guard let text = FommiNodeStatus(path.path, hostname) else { throw TailnetError.network }
        defer { free(text) }
        let data = Data(bytes: text, count: strlen(text))
        if data == Data("keychain".utf8) { throw TailnetError.keychain }
        return data
    }

    func stop(forget: Bool) throws {
        guard FommiNodeStop(forget ? 1 : 0) != 0 else { throw TailnetError.keychain }
    }

    func relay(binding: String, peer: String, address: String, ticket: Data) throws -> UInt16 {
        guard ticket.count == 32, TailnetDevice.address(address) == address else { throw Problem.noRoute }
        let value = ticket.withUnsafeBytes { FommiNodeRelay(binding, peer, address, $0.baseAddress) }
        guard let port = UInt16(exactly: value), port > 0 else { throw Problem.noRoute }
        return port
    }
}
#endif
