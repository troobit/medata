import Foundation
import Testing
@testable import Platform

/// `Credentials` against the simulator's Keychain, with the app's entitlements (platform 3.1–3.3).
/// The tests use the entry points that take an account name, so they touch no credential the app keeps.
struct CredentialsTests {
    private let credentials = Credentials()
    private let account = "CredentialsTests-\(UUID())"

    @Test func setGetOverwriteAndDelete() throws {
        try credentials.set("first", account: account)
        #expect(try credentials.get(account: account) == "first")

        try credentials.set("second", account: account)
        #expect(try credentials.get(account: account) == "second")

        try credentials.delete(account: account)
        #expect(try credentials.get(account: account) == nil)
    }

    @Test func getOfAMissingKeyGivesNil() throws {
        #expect(try credentials.get(account: account) == nil)
    }

    @Test func deleteOfAMissingKeySucceeds() throws {
        try credentials.delete(account: account)
    }

    /// Under an account that is no other credential's, so typing one key writes over none.
    @Test func theFoodDataCentralKeyHasItsOwnAccount() {
        let others: [CredentialKey] = [
            .sensorPairing, .libreLinkUpEmail, .libreLinkUpPassword, .libreLinkUpSession, .remoteAnthropic, .remoteOpenAI,
        ]
        #expect(CredentialKey.foodDataCentral.account == "foodDataCentral")
        #expect(!others.map(\.account).contains(CredentialKey.foodDataCentral.account))
    }
}
