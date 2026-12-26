import Foundation

/// The app's data container on a phone, as a cable reaches it: one file at a time, and nothing run
/// on the phone.
protocol PhoneContainer {
    /// Copies a file of the container to a place on the Mac. `bytes` is its size, where known.
    func copy(from path: String, to file: URL, bytes: Int?) throws
    /// Copies a file of the Mac to a path of the container.
    func copy(_ file: URL, to path: String) throws
}

/// A phone reached with `devicectl`, by the calls of `archive/research:tools/field_loop/field_pull.py`.
struct Devicectl: PhoneContainer {
    static let app = "rtob.MeData"

    /// As `xcrun devicectl list devices` shows it: its name or an identifier.
    var device: String
    var xcrun = URL(filePath: "/usr/bin/xcrun")

    func copy(from path: String, to file: URL, bytes: Int?) throws {
        try copy("from", source: path, destination: file.path(percentEncoded: false), bytes: bytes ?? 0)
    }

    func copy(_ file: URL, to path: String) throws {
        try copy("to", source: file.path(percentEncoded: false), destination: path, bytes: 0)
    }

    /// Throws what `devicectl` says where it fails. It gives up after two minutes and a second for
    /// each megabyte, as with a phone that is locked or was unplugged.
    private func copy(_ direction: String, source: String, destination: String, bytes: Int) throws {
        let process = Process()
        process.executableURL = xcrun
        process.arguments = [
            "devicectl", "device", "copy", direction, "--device", device,
            "--domain-type", "appDataContainer", "--domain-identifier", Self.app,
            "--source", source, "--destination", destination, "--timeout", "\(120 + bytes / 1_000_000)", "--quiet",
        ]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let wait = try process.start()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        wait()
        guard process.terminationStatus == 0 else {
            throw Refusal(String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
