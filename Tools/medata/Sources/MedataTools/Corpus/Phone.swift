import Foundation

/// The app's data container on a phone, as a cable reaches it: one file at a time, and nothing run
/// on the phone.
protocol PhoneContainer {
    /// Copies a file of the container to a place on the Mac. `bytes` is its size, where known.
    func copy(from path: String, to file: URL, bytes: Int?) throws
    /// Copies a file of the Mac to a path of the container.
    func copy(_ file: URL, to path: String) throws
}

/// An app on a phone, reached with `devicectl`: Medata, unless another is named.
struct Devicectl: PhoneContainer {
    /// Where files are on the phone.
    private enum Domain {
        case container, crashLogs
    }

    /// The app was ended, of which `devicectl` says nothing.
    struct AppEnded: Error, CustomStringConvertible {
        let description = "the runner was ended before it was done"
    }

    /// As `xcrun devicectl list devices` shows it: its name or an identifier.
    var device: String
    var app = "rtob.MeData"
    var xcrun = URL(filePath: "/usr/bin/xcrun")

    func copy(from path: String, to file: URL, bytes: Int?) throws {
        try copy("from", .container, source: path, destination: file.path(percentEncoded: false), bytes: bytes ?? 0)
    }

    func copy(_ file: URL, to path: String) throws {
        try copy(file, to: path, bytes: 0)
    }

    /// Copies a file, or a folder with what it holds, making the folders of `path` that are not there.
    func copy(_ file: URL, to path: String, bytes: Int) throws {
        try copy("to", .container, source: file.path(percentEncoded: false), destination: path, bytes: bytes)
    }

    func copy(crashLog name: String, to file: URL) throws {
        try copy("from", .crashLogs, source: name, destination: file.path(percentEncoded: false), bytes: 0)
    }

    /// The paths of everything in a folder of the container.
    func files(in folder: String) throws -> [String] {
        try files(.container, ["--subdirectory", folder])
    }

    /// The names of the phone's reports of processes that crashed or were ended.
    func crashLogs() throws -> [String] {
        try files(.crashLogs, [])
    }

    /// Throws where the phone cannot be reached or is locked.
    func checkUnlocked() throws {
        struct Answer: Decodable {
            struct Result: Decodable { var passcodeRequired: Bool }
            var result: Result
        }
        let answer = try JSONDecoder().decode(Answer.self, from: run(["info", "lockState"], ["--timeout", "30", "--quiet", "--json-output", "-"]))
        if answer.result.passcodeRequired { throw Refusal("\(device) is locked; unlock it and try again") }
    }

    /// Starts the app in the foreground, ending one that runs, and returns when it exits. What it
    /// prints goes to standard error. `devicectl` succeeds for an app that crashed, and for one that was
    /// ended fails with nothing said, which throws `AppEnded`.
    func launch(_ arguments: [String], timeout: Int) throws {
        do {
            try run(
                ["process", "launch"], ["--console", "--terminate-existing", "--timeout", "\(timeout)", "--quiet", app, "--"] + arguments, isShown: true
            )
        } catch let error as Refusal where error.description.isEmpty {
            throw AppEnded()
        }
    }

    /// Gives up after two minutes and a second for each megabyte, as with a phone that is locked or was unplugged.
    private func copy(_ direction: String, _ domain: Domain, source: String, destination: String, bytes: Int) throws {
        try run(["copy", direction], self.domain(domain) + [
            "--source", source, "--destination", destination, "--timeout", "\(120 + bytes / 1_000_000)", "--quiet",
        ])
    }

    private func files(_ domain: Domain, _ options: [String]) throws -> [String] {
        struct Answer: Decodable {
            struct Result: Decodable { var files: [File] }
            struct File: Decodable { var relativePath: String }
            var result: Result
        }
        let answer = try run(["info", "files"], self.domain(domain) + options + ["--timeout", "120", "--quiet", "--json-output", "-"])
        return try JSONDecoder().decode(Answer.self, from: answer).result.files.map(\.relativePath)
    }

    private func domain(_ domain: Domain) -> [String] {
        switch domain {
        case .container: ["--domain-type", "appDataContainer", "--domain-identifier", app]
        case .crashLogs: ["--domain-type", "systemCrashLogs"]
        }
    }

    /// What `devicectl` prints. Throws what it says where it fails.
    @discardableResult
    private func run(_ command: [String], _ options: [String], isShown: Bool = false) throws -> Data {
        let process = Process()
        process.executableURL = xcrun
        process.arguments = ["devicectl", "device"] + command + ["--device", device] + options
        let (output, errors) = (Pipe(), Pipe())
        process.standardOutput = isShown ? FileHandle.standardError : output
        process.standardError = errors
        let wait = try process.start()
        // Its errors are few, so they wait in their pipe while its output is read.
        let printed = isShown ? Data() : output.fileHandleForReading.readDataToEndOfFile()
        let said = errors.fileHandleForReading.readDataToEndOfFile()
        wait()
        guard process.terminationStatus == 0 else {
            throw Refusal(String(decoding: printed + said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return printed
    }
}
