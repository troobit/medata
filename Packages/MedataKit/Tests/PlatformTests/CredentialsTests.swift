import Foundation
import Security
import Testing
@testable import Platform

@Test func keychainItemIsSharedThisDeviceOnlyAndNotSynchronised() {
    let item = Credentials.item(account: "account", secret: "secret")

    #expect(item[kSecClass as String] as? String == kSecClassGenericPassword as String)
    #expect(item[kSecAttrAccount as String] as? String == "account")
    #expect(item[kSecAttrAccessGroup as String] as? String == "6G974YC4Z2.rtob.MeData.shared")
    #expect(item[kSecAttrAccessible as String] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    #expect(item[kSecAttrSynchronizable as String] as? Bool == false)
    #expect(item[kSecValueData as String] as? Data == Data("secret".utf8))
}

@Test func keychainQueryNamesTheSharedGroupAndNoSynchronisedItem() {
    let query = Credentials.query(account: "account")

    #expect(query[kSecAttrAccount as String] as? String == "account")
    #expect(query[kSecAttrAccessGroup as String] as? String == "6G974YC4Z2.rtob.MeData.shared")
    #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
}
