import CryptoKit
import Foundation
import Platform

/// What a sign-in gave: the token, when it expires, the user identifier and the host that answered.
public struct LibreLinkUpSignIn: Sendable, Equatable {
    public let token: String
    public let expires: Date
    public let userID: String
    /// The regional host the sign-in ended at; later requests go there.
    public let host: String

    public init(token: String, expires: Date, userID: String, host: String) {
        self.token = token
        self.expires = expires
        self.userID = userID
        self.host = host
    }

    /// The session that reads `patientID`'s readings.
    public func session(patientID: String) -> LibreLinkUpSession {
        LibreLinkUpSession(token: token, expires: expires, host: host, accountID: Self.accountID(forUser: userID), patientID: patientID)
    }

    /// The `account-id` header: the SHA-256 of the user identifier, in hexadecimal.
    public static func accountID(forUser userID: String) -> String {
        SHA256.hash(data: Data(userID.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// What a signed-in request needs, kept in `Credentials` as one JSON string. Nothing about the
/// account is kept anywhere else (platform 3.1).
public struct LibreLinkUpSession: Codable, Sendable, Equatable {
    public let token: String
    public let expires: Date
    public let host: String
    /// The hashed user identifier.
    public let accountID: String
    /// The one person the account follows (glucose 5.2).
    public let patientID: String

    public init(token: String, expires: Date, host: String, accountID: String, patientID: String) {
        self.token = token
        self.expires = expires
        self.host = host
        self.accountID = accountID
        self.patientID = patientID
    }

    /// The stored session; nil when none is stored. Throws `credentialsUnavailable` when the
    /// store cannot be read or what it holds is not a session (5.6).
    public static func read(from credentials: any CredentialStore) throws(LibreLinkUpError) -> LibreLinkUpSession? {
        do {
            guard let stored = try credentials.get(.libreLinkUpSession) else { return nil }
            return try JSONDecoder().decode(LibreLinkUpSession.self, from: Data(stored.utf8))
        } catch {
            throw .credentialsUnavailable
        }
    }

    public func save(to credentials: any CredentialStore) throws {
        try credentials.set(String(decoding: try JSONEncoder().encode(self), as: UTF8.self), for: .libreLinkUpSession)
    }
}
