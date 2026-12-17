import Foundation
import Security

/// The name of one stored secret. Each spec that stores a credential adds its case.
public enum CredentialKey: Sendable {
    var account: String {
        switch self {}
    }
}

/// A Keychain call failed with this status.
public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

/// The only place a secret is persisted (platform 3.1): Keychain generic passwords in the access group
/// shared with the widgets, readable after the first unlock, never synchronised and never restored
/// onto another device (platform 3.2, 3.3).
public struct Credentials: Sendable {
    /// `$(AppIdentifierPrefix)rtob.MeData.shared` in the entitlements of the app and the widgets.
    static let accessGroup = "6G974YC4Z2.rtob.MeData.shared"
    private static let service = "rtob.MeData"

    public init() {}

    public func set(_ secret: String, for key: CredentialKey) throws {
        try set(secret, account: key.account)
    }

    public func get(_ key: CredentialKey) throws -> String? {
        try get(account: key.account)
    }

    public func delete(_ key: CredentialKey) throws {
        try delete(account: key.account)
    }

    // The account-name forms are what the public calls use, and what tests reach while `CredentialKey` has no case.

    func set(_ secret: String, account: String) throws {
        var status = SecItemAdd(Self.item(account: account, secret: secret) as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let secretOnly = [kSecValueData as String: Data(secret.utf8)]
            status = SecItemUpdate(Self.query(account: account) as CFDictionary, secretOnly as CFDictionary)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func get(account: String) throws -> String? {
        var query = Self.query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    func delete(account: String) throws {
        let status = SecItemDelete(Self.query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// Finds one account's item.
    static func query(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrSynchronizable as String: false
        ]
    }

    /// The item as it is first stored.
    static func item(account: String, secret: String) -> [String: Any] {
        var item = query(account: account)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecValueData as String] = Data(secret.utf8)
        return item
    }
}
