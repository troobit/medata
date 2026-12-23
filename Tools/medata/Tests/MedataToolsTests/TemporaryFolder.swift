import Foundation

/// An empty folder that goes when the value does.
struct TemporaryFolder: ~Copyable {
    let url = URL.temporaryDirectory.appending(path: "medata-tools-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
