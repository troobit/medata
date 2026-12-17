import Foundation

/// A fresh directory standing in for `Application Support/Medata/`.
func temporaryDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "MedataTests-\(UUID().uuidString)")
}

func contents(of directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path)
}
