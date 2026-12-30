import Foundation

/// A file of `Fixtures/`.
func fixture(_ name: String) throws -> Data {
    guard let file = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try Data(contentsOf: file)
}

extension StubProtocol.Server {
    /// Answers every request with the recorded reply of that name.
    convenience init(replying name: String) throws {
        let data = try fixture(name)
        self.init { _ in (200, [:], data) }
    }
}
