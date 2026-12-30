import Foundation
import Security

/// A credential Medata keeps. Each spec that needs one adds its case and the account name it is
/// stored under (glucose, estimation).
public enum CredentialKey: Sendable {
    /// What is kept from pairing the sensor (glucose design, Sensor).
    case sensorPairing
    /// The LibreLinkUp account's email and password, and the session a sign-in gave (glucose design, LibreLinkUp).
    case libreLinkUpEmail, libreLinkUpPassword, libreLinkUpSession
    /// The user's own key for each provider of remote models (estimation design, Settings).
    case remoteAnthropic, remoteOpenAI
    /// The user's own key for USDA FoodData Central (lookup design, Online).
    case foodDataCentral

    var account: String {
        switch self {
        case .sensorPairing: "sensorPairing"
        case .libreLinkUpEmail: "libreLinkUpEmail"
        case .libreLinkUpPassword: "libreLinkUpPassword"
        case .libreLinkUpSession: "libreLinkUpSession"
        case .remoteAnthropic: "remoteAnthropic"
        case .remoteOpenAI: "remoteOpenAI"
        case .foodDataCentral: "foodDataCentral"
        }
    }
}

/// Where secrets are kept, as the code that uses them sees it. `Credentials` is the one conformer
/// in the app; tests of that code pass one that holds them in memory, since the Keychain needs the
/// app's entitlements.
public protocol CredentialStore: Sendable {
    func set(_ secret: String, for key: CredentialKey) throws
    /// Nil when nothing is stored for `key`. Throws when the store cannot be read.
    func get(_ key: CredentialKey) throws -> String?
    func delete(_ key: CredentialKey) throws
}

/// The only place a secret is persisted (platform 3.1): Keychain generic passwords in the access
/// group shared with the widgets, readable after the first unlock following a restart (3.2) and
/// never restored onto another device (3.3).
public struct Credentials: CredentialStore {
    /// `$(AppIdentifierPrefix)$(MEDATA_BUNDLE_ID).shared` in `Config/Medata.entitlements`.
    static let accessGroup = "6G974YC4Z2.rtob.MeData.shared"
    static let service = "rtob.MeData"

    public init() {}

    public func set(_ secret: String, for key: CredentialKey) throws {
        try set(secret, account: key.account)
    }

    /// Nil when nothing is stored for `key`. Throws when the Keychain cannot be read.
    public func get(_ key: CredentialKey) throws -> String? {
        try get(account: key.account)
    }

    public func delete(_ key: CredentialKey) throws {
        try delete(account: key.account)
    }

    // MARK: - By account name

    func set(_ secret: String, account: String) throws {
        let data = Data(secret.utf8)
        var add = query(account: account)
        add[kSecValueData as String] = data
        var status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData as String: data]
            status = SecItemUpdate(query(account: account) as CFDictionary, update as CFDictionary)
        }
        guard status == errSecSuccess else { throw CredentialsError(status: status) }
    }

    func get(account: String) throws -> String? {
        var search = query(account: account)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw CredentialsError(status: status) }
        return String(decoding: data, as: UTF8.self)
    }

    func delete(account: String) throws {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CredentialsError(status: status) }
    }

    /// The item every call reads or writes.
    func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: Self.accessGroup,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

/// A Keychain call failed with `status`.
public struct CredentialsError: Error {
    public let status: OSStatus
}
