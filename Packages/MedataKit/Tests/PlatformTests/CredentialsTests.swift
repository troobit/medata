import Foundation
import Security
import Testing
@testable import Platform

/// The Keychain item every credential is stored as (platform 3.2, 3.3). Storing and reading run in
/// the app's tests (`MedataTests/CredentialsTests`), where the app's entitlements apply.
struct CredentialsTests {
    private let query = Credentials().query(account: "account")

    @Test func theQueryIsAGenericPasswordForTheAccount() {
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrAccount as String] as? String == "account")
    }

    @Test func theQueryCarriesTheAccessGroupSharedWithTheWidgets() {
        #expect(query[kSecAttrAccessGroup as String] as? String == "6G974YC4Z2.rtob.MeData.shared")
    }

    @Test func theQueryIsReadableAfterFirstUnlockOnThisDeviceOnly() {
        #expect(query[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    @Test func theQueryIsNotSynchronisable() {
        #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
    }
}
