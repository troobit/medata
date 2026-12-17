import Foundation

/// A meal's images, depth and mask as files at `meals/<meal id>/` (platform 1.2).
/// A file is written once: there is no overwrite or append call (platform 1.3).
public struct ArtefactStore: Sendable {
    private let meals: URL

    /// `directory` is the one given to `Storage`.
    public init(directory: URL) {
        meals = Storage.meals(in: directory)
    }

    /// Throws if the meal already has a file of this name, and leaves that file as it is.
    public func write(_ data: Data, meal: UUID, name: String) throws {
        let files = FileManager.default
        let folder = folder(meal)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)

        // The bytes are written under a temporary name and then linked to the real one,
        // so the name appears with the whole file or not at all, and never replaces a file.
        let temporary = folder.appending(path: ".\(UUID().uuidString)")
        defer { try? files.removeItem(at: temporary) }
        try data.write(to: temporary)
        try files.linkItem(at: temporary, to: folder.appending(path: name))
    }

    public func url(meal: UUID, name: String) -> URL? {
        let url = folder(meal).appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func deleteAll(meal: UUID) throws {
        let folder = folder(meal)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// The meals that have a folder, for the launch sweep.
    public func mealsWithFiles() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: meals.path)) ?? []
        return names.compactMap(UUID.init(uuidString:))
    }

    private func folder(_ meal: UUID) -> URL {
        meals.appending(path: meal.uuidString)
    }
}
