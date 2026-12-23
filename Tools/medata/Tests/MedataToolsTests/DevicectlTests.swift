import Foundation
import Testing
@testable import MedataTools

/// The calls made to `devicectl`, against a script standing in for `xcrun`. No test reaches a phone.
struct DevicectlTests {
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    /// Writes its arguments, one a line, to `arguments`, then does what `body` says.
    private func devicectl(_ body: String) throws -> Devicectl {
        let script = folder.url.appending(path: "xcrun")
        try Data("#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(folder.url.path())arguments'\n\(body)\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path())
        return Devicectl(device: "a phone", xcrun: script)
    }

    private func arguments() throws -> [String] {
        try String(contentsOf: folder.url.appending(path: "arguments"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    /// `xcrun devicectl help device copy from`, Xcode 27.3.
    @Test func aFileIsCopiedFromTheAppsContainer() throws {
        let file = folder.url.appending(path: "a file.partial")
        // The destination is the fourteenth word.
        let devicectl = try devicectl(#"printf copied > "${14}""#)
        try devicectl.copy(from: "Library/Application Support/Medata/developer/outbox/manifest.json", to: file, bytes: 300_000_000)
        #expect(try arguments() == [
            "devicectl", "device", "copy", "from", "--device", "a phone", "--domain-type", "appDataContainer", "--domain-identifier", "rtob.MeData",
            "--source", "Library/Application Support/Medata/developer/outbox/manifest.json", "--destination", file.path(percentEncoded: false),
            "--timeout", "420", "--quiet",
        ])
        #expect(try Data(contentsOf: file) == Data("copied".utf8))
    }

    /// `xcrun devicectl help device copy to`, Xcode 27.3.
    @Test func aFileIsCopiedToTheAppsContainer() throws {
        let file = folder.url.appending(path: "pulled-1.ready")
        try devicectl("").copy(file, to: "Library/Application Support/Medata/developer/inbox/pulled-1.ready")
        #expect(try arguments() == [
            "devicectl", "device", "copy", "to", "--device", "a phone", "--domain-type", "appDataContainer", "--domain-identifier", "rtob.MeData",
            "--source", file.path(percentEncoded: false), "--destination", "Library/Application Support/Medata/developer/inbox/pulled-1.ready",
            "--timeout", "120", "--quiet",
        ])
    }

    @Test func aCallThatFailsThrowsWhatItSaid() throws {
        let devicectl = try devicectl("echo 'ERROR: the device is locked' >&2; exit 3")
        #expect(throws: Refusal("ERROR: the device is locked")) { try devicectl.copy(from: "a", to: folder.url.appending(path: "b"), bytes: nil) }
    }
}
