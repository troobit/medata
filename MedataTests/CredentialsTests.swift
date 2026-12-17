import Foundation
@testable import Platform
import Testing

/// Against the simulator's Keychain, through the account-name entry point: `CredentialKey` has no case yet.
@Test func credentialsSetGetOverwriteAndDelete() throws {
    let credentials = Credentials()
    let account = "test-\(UUID().uuidString)"
    defer { try? credentials.delete(account: account) }

    #expect(try credentials.get(account: account) == nil)

    try credentials.set("first", account: account)
    #expect(try credentials.get(account: account) == "first")

    try credentials.set("second", account: account)
    #expect(try credentials.get(account: account) == "second")

    try credentials.delete(account: account)
    #expect(try credentials.get(account: account) == nil)
    try credentials.delete(account: account)
}
