import Foundation

struct TailnetCredential: Codable, Sendable {
    let clientID: String
    let secret: String

    var valid: Bool {
        !clientID.isEmpty && clientID.utf8.count <= 128 &&
        clientID.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
            (97...122).contains($0) || $0 == 45 || $0 == 95 } &&
        secret.hasPrefix("tskey-client-") && (20...1024).contains(secret.utf8.count) &&
        secret.utf8.allSatisfy { (33...126).contains($0) }
    }
}

enum TailnetAPI {
    static let scope = "devices:core:read"
    static let tokenURL = URL(string: "https://api.tailscale.com/api/v2/oauth/token")!
    static let devicesURL = URL(string: "https://api.tailscale.com/api/v2/tailnet/-/devices?fields=all")!

    // These requests carry secrets. Never forward either request to a redirect destination.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func request(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 24
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, response.url == request.url else { throw TailnetError.invalid }
        try validate(http.statusCode)
        let limit = request.url == tokenURL ? 16_384 : 16_777_216
        guard response.expectedContentLength <= limit else { throw TailnetError.invalid }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw TailnetError.invalid }
            data.append(byte)
        }
        return data
    }

    static func validate(_ status: Int) throws {
        switch status {
        case 200: return
        case 400, 401, 403: throw TailnetError.denied
        case 429: throw TailnetError.throttled
        default: throw TailnetError.network
        }
    }

    static func directory(_ credential: TailnetCredential,
                          fetch: @Sendable (URLRequest) async throws -> Data = request) async throws -> TailnetSnapshot {
        guard credential.valid else { throw TailnetError.credentials }
        let fields = ["grant_type": "client_credentials", "scope": scope,
                      "client_id": credential.clientID, "client_secret": credential.secret]
        let body = fields.sorted { $0.key < $1.key }.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&")
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        struct Token: Decodable { let access_token: String; let token_type: String; let scope: String? }
        let token = try JSONDecoder().decode(Token.self, from: try await fetch(request))
        guard token.token_type.lowercased() == "bearer", token.scope.map({ $0 == scope }) ?? true,
              !token.access_token.isEmpty, token.access_token.utf8.count < 8192,
              token.access_token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw TailnetError.denied }
        try Task.checkCancellation()
        var devices = URLRequest(url: devicesURL)
        devices.setValue("Bearer " + token.access_token, forHTTPHeaderField: "Authorization")
        return try TailnetSnapshot.api(await fetch(devices), clientID: credential.clientID)
    }
}
