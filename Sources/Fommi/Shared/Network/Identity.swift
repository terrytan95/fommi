import CryptoKit
import Foundation
import Security
import X509

// No network address, peer-supplied name or system-wide trust exception identifies a device.
struct Fingerprint: Codable, Equatable, Sendable {
    let bytes: Data

    init(certificate: SecCertificate, now: Date = .now) throws {
        let leaf = try Certificate(certificate)
        guard leaf.issuer == leaf.subject, leaf.notValidBefore <= now, now < leaf.notValidAfter,
              leaf.signatureAlgorithm == .ecdsaWithSHA256,
              P256.Signing.PublicKey(leaf.publicKey) != nil,
              leaf.publicKey.isValidSignature(leaf.signature, for: leaf) else { throw Problem.identity }
        bytes = Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data))
    }

    var display: String {
        // Display the same 128 bits on both screens. Always pin the complete SHA-256 digest.
        let hex = bytes.prefix(16).map { String(format: "%02X", $0) }
        return stride(from: 0, to: hex.count, by: 2)
            .map { hex[$0...($0 + 1)].joined() }.joined(separator: " ")
    }
}

struct DeviceIdentity: Codable, Sendable {
    private let key: Data
    private let certificate: Data

    init() throws {
        let signing = P256.Signing.PrivateKey()
        let subject = try DistinguishedName { CommonName("Fommi") }
        let leaf = try Certificate(
            version: .v3, serialNumber: .init(), publicKey: .init(signing.publicKey),
            notValidBefore: Date().addingTimeInterval(-300),
            notValidAfter: Date().addingTimeInterval(5 * 365 * 86400),
            issuer: subject, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions {
                Critical(BasicConstraints.notCertificateAuthority)
                Critical(KeyUsage(digitalSignature: true))
                try ExtendedKeyUsage([.serverAuth, .clientAuth])
            }, issuerPrivateKey: .init(signing))
        key = signing.x963Representation
        certificate = SecCertificateCopyData(try SecCertificate.makeWithCertificate(leaf)) as Data
    }

    func expiresSoon(at now: Date = .now) -> Bool {
        guard let leaf = try? Certificate(derEncoded: Array(certificate)) else { return false }
        return leaf.notValidAfter.timeIntervalSince(now) <= 30 * 86400
    }

    func credentials() throws -> (identity: SecIdentity, fingerprint: Fingerprint) {
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                                           kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let leaf = SecCertificateCreateWithData(nil, certificate as CFData),
              let secret = SecKeyCreateWithData(key as CFData, attributes as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, leaf, secret) else { throw Problem.identity }
        return (identity, try Fingerprint(certificate: leaf))
    }
}

protocol PairingStore: Actor {
    func storedIdentity() throws -> DeviceIdentity?
    func identity() throws -> DeviceIdentity
    func pins() throws -> [UUID: Fingerprint]
    func remember(_ peer: Fingerprint, for device: UUID) throws
    func forget(_ device: UUID) throws
}

// Keep the private key and bindings in separate, device-local Keychain items. An unreadable
// record or a concurrent creator must never silently replace the identity.
actor DeviceKeychain: PairingStore {
    static let shared = DeviceKeychain()
    private let identityKey = "tls-identity-v1"
    private let pinsKey = "controller-pins-v1"

    #if os(iOS)
    private let lockKey = "controller-app-lock-v1"

    func appLockEnabled() throws -> Bool { try load(lockKey) ?? false }

    func setAppLockEnabled(_ enabled: Bool) throws {
        try Task.checkCancellation()
        try save(enabled, key: lockKey, replace: true)
    }
    #endif

    private nonisolated func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "dev.terrytan.Fommi.pairing",
         kSecAttrAccount: key, kSecAttrSynchronizable: false]
    }

    fileprivate nonisolated func load<T: Decodable>(_ key: String) throws -> T? {
        var request = query(key)
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data,
              let value = try? JSONDecoder().decode(T.self, from: data) else { throw Problem.secureStore }
        return value
    }

    fileprivate nonisolated func save<T: Encodable>(_ value: T, key: String, replace: Bool) throws {
        var attributes = query(key)
        let data = try JSONEncoder().encode(value)
        attributes[kSecValueData] = data
        #if os(iOS)
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if replace && status == errSecDuplicateItem {
            status = SecItemUpdate(query(key) as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw Problem.secureStore }
    }

    private let tailnetKey = "tailscale-devices-read-v1"

    func tailnetCredential() throws -> TailnetCredential? { try load(tailnetKey) }

    func storeTailnet(_ credential: TailnetCredential?) throws {
        if let credential {
            try save(credential, key: tailnetKey, replace: true)
        } else {
            let status = SecItemDelete(query(tailnetKey) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem.secureStore }
        }
    }

    func storedIdentity() throws -> DeviceIdentity? { try load(identityKey) }

    func identity() throws -> DeviceIdentity {
        if let existing = try storedIdentity() { return existing }
        let identity = try DeviceIdentity()
        try save(identity, key: identityKey, replace: false)
        return identity
    }

    func pins() throws -> [UUID: Fingerprint] {
        let saved: [UUID: Fingerprint] = try load(pinsKey) ?? [:]
        guard saved.values.allSatisfy({ $0.bytes.count == 32 }) else { throw Problem.secureStore }
        return saved
    }

    func remember(_ peer: Fingerprint, for device: UUID) throws {
        var current = try pins()
        if let pinned = current[device], pinned != peer { throw Problem.changedPeer }
        guard !current.contains(where: { $0.key != device && $0.value == peer }) else { throw Problem.duplicatePeer }
        current[device] = peer
        try save(current, key: pinsKey, replace: true)
    }

    func forget(_ device: UUID) throws {
        var current = try pins()
        guard current.removeValue(forKey: device) != nil else { return }
        try save(current, key: pinsKey, replace: true)
    }
}

#if os(macOS)
struct TrustedDevice: Codable, Equatable, Identifiable {
    let host: Fingerprint
    let controller: Fingerprint
    var name: String?

    var id: Data { host.bytes + controller.bytes }

    var displayName: String {
        if let name, PairDigits.validName(name) { return name }
        return L("Unnamed device")
    }

    func matches(_ other: Self) -> Bool {
        host == other.host && controller == other.controller
    }
}

// Inbound authority is separate from controller pins. Serialize changes with admission and revocation.
@MainActor protocol HostTrustStore {
    func readTrust() throws -> [TrustedDevice]
    func writeTrust(_ devices: [TrustedDevice]) throws
}

@MainActor struct KeychainTrustStore: HostTrustStore {
    func readTrust() throws -> [TrustedDevice] {
        let devices: [TrustedDevice] = try DeviceKeychain.shared.load("host-trust-v1") ?? []
        guard devices.allSatisfy({ $0.host.bytes.count == 32 && $0.controller.bytes.count == 32 &&
                                   $0.host != $0.controller }) else { throw Problem.secureStore }
        return devices
    }

    func writeTrust(_ devices: [TrustedDevice]) throws {
        try DeviceKeychain.shared.save(devices, key: "host-trust-v1", replace: true)
    }
}
#endif
