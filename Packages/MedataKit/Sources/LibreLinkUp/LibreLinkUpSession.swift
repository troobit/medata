import Foundation
import Platform

/// What a sign-in gives: the token, its expiry, the account's regional host and the hashed user
/// identifier sent as `account-id`.
public struct LibreLinkUpAuth: Codable, Sendable, Equatable {
    public let token: String
    /// Nil when LibreLinkUp gives none.
    public let expires: Date?
    public let host: URL
    /// The SHA-256 of the user identifier, in lowercase hexadecimal.
    public let accountID: String

    public init(token: String, expires: Date?, host: URL, accountID: String) {
        self.token = token
        self.expires = expires
        self.host = host
        self.accountID = accountID
    }
}

/// The signed-in session and the one person the account follows, stored whole in `Credentials`
/// as one JSON string under `libreLinkUpSession`. Nothing about the account is kept outside
/// `Credentials` (platform 3.1).
public struct LibreLinkUpSession: Codable, Sendable, Equatable {
    public let auth: LibreLinkUpAuth
    public let patientID: String

    public init(auth: LibreLinkUpAuth, patientID: String) {
        self.auth = auth
        self.patientID = patientID
    }

    /// The stored session; nil when there is none. Throws `credentialsUnavailable` when it cannot
    /// be read or does not decode.
    public static func load(from credentials: any CredentialStore) throws(LibreLinkUpError) -> LibreLinkUpSession? {
        let json: String?
        do {
            json = try credentials.get(.libreLinkUpSession)
        } catch {
            throw .credentialsUnavailable
        }
        guard let json else { return nil }
        guard let session = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)) else { throw .credentialsUnavailable }
        return session
    }

    public func save(to credentials: any CredentialStore) throws(LibreLinkUpError) {
        do {
            try credentials.set(String(decoding: try JSONEncoder().encode(self), as: UTF8.self), for: .libreLinkUpSession)
        } catch {
            throw .credentialsUnavailable
        }
    }
}
