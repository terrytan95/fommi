import Foundation
import Security

protocol InvitationExchange: Actor {
    nonisolated var supported: Bool { get }
    func publish(_ code: PairingCode) throws -> String
    func withdraw(_ id: String) throws
    func invitations() throws -> [String]
}

// The synchronizable item is one expiring invitation. Private keys and saved pins stay on device.
actor AccountPairing: InvitationExchange {
    static let shared = AccountPairing()
    private static let suffix = ".dev.terrytan.Fommi.pairing"

    nonisolated var supported: Bool { Self.accessGroup != nil }

    private static var accessGroup: String? {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil)
                as? [String] else { return nil }
        return groups.first(where: validGroup)
        #elseif targetEnvironment(simulator)
        return nil
        #else
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FommiPairingGroup") as? String,
              validGroup(group) else { return nil }
        return group
        #endif
    }

    static func validGroup(_ group: String) -> Bool {
        let prefix = group.dropLast(suffix.count)
        return group.hasSuffix(suffix) && prefix.count == 10 &&
            prefix.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    private func query() throws -> [CFString: Any] {
        guard let group = Self.accessGroup else { throw Problem.accountUnavailable }
        return [kSecClass: kSecClassGenericPassword, kSecAttrAccessGroup: group,
                kSecAttrService: "dev.terrytan.Fommi.account-invitation-v1",
                kSecUseDataProtectionKeychain: true, kSecAttrSynchronizable: true]
    }

    func publish(_ code: PairingCode) throws -> String {
        try code.validate(at: .now)
        var attributes = try query()
        let id = "\(code.expires).\(UUID().uuidString)"
        attributes[kSecAttrAccount] = id
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
        attributes[kSecValueData] = Data(try code.text().utf8)
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw Problem.secureStore }
        return id
    }

    func withdraw(_ id: String) throws {
        var attributes = try query()
        attributes[kSecAttrAccount] = id
        let result = SecItemDelete(attributes as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw Problem.secureStore }
    }

    static func active(_ id: String, at now: Date) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        let time = Int64(now.timeIntervalSince1970)
        guard parts.count == 2, UUID(uuidString: String(parts[1])) != nil,
              let expiry = Int64(parts[0]) else { return false }
        return time < expiry && expiry <= time + Int64(PairingCode.lifetime + 30)
    }

    func invitations() throws -> [String] {
        var search = try query()
        search[kSecReturnAttributes] = true
        search[kSecMatchLimit] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw Problem.secureStore }
        var invitations = [String]()
        // Password queries cannot request all items and return their data in the same call.
        for item in items {
            guard let id = item[kSecAttrAccount as String] as? String, Self.active(id, at: .now) else { continue }
            var lookup = try query()
            lookup[kSecAttrAccount] = id
            lookup[kSecReturnData] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &value)
            if status == errSecItemNotFound { continue }
            guard status == errSecSuccess, let bytes = value as? Data else { throw Problem.secureStore }
            guard bytes.count <= 1024, let text = String(data: bytes, encoding: .utf8),
                  let code = try? PairingCode.read(text), code.kind == .desktop,
                  id.hasPrefix("\(code.expires).") else { continue }
            invitations.append(text)
            if invitations.count > 1 { break }
        }
        return invitations
    }
}

extension Workspace {
    func pairUsingAccount(_ exchange: any InvitationExchange = AccountPairing.shared,
                          open: (String, DeviceIdentity) throws -> Link = {
                              try Link(address: $0, port: PairingCode.port, device: $1)
                          }) async throws {
        guard !accessLocked, !demo, !storageError, session.target == nil, !pairingByCode else { throw Problem.busy }
        guard exchange.supported else { throw Problem.accountUnavailable }
        let end = ContinuousClock.now + .seconds(PairingCode.lifetime)
        while ContinuousClock.now < end {
            try Task.checkCancellation()
            let invitations = try await exchange.invitations()
            try Task.checkCancellation()
            guard invitations.count <= 1 else { throw Problem.multipleInvitations }
            if let text = invitations.first {
                try await pair(text, open: open)
                return
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw Problem.accountTimeout
    }
}
