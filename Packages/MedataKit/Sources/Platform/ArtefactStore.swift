import Foundation

/// A meal's images, depth and mask, as files outside the database in `meals/<meal id>/`
/// (platform 1.2, 1.3). A file once written is never changed: there is no overwrite or append.
public struct ArtefactStore: Sendable {
    private let meals: URL

    /// `directory` is `Application Support/Medata/` (`URL.medataDirectory`).
    public init(directory: URL) {
        meals = directory.appending(path: Layout.meals, directoryHint: .isDirectory)
    }

    /// Writes `data` as `name` in the meal's folder. A reader sees the whole file or none of it.
    /// Throws if the file exists, leaving it as it was (1.3).
    public func write(_ data: Data, meal: UUID, name: String) throws {
        let folder = folder(meal)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The bytes go to a hidden name in the same folder, so the file takes the folder's
        // protection, then link(2) gives them the real name. link(2) fails when the name exists
        // and never replaces it, in one step.
        let partial = folder.appending(path: ".\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: partial) }
        try data.write(to: partial)
        try FileManager.default.linkItem(at: partial, to: folder.appending(path: name))
    }

    /// The file's location, or nil when the meal has no file of that name.
    public func url(meal: UUID, name: String) -> URL? {
        let url = folder(meal).appending(path: name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Removes the meal's folder and every file in it. A meal with no folder is not an error.
    public func deleteAll(meal: UUID) throws {
        let folder = folder(meal)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    /// Every file of the meal, for the export archive (records design, Export). A hidden name left
    /// by an interrupted `write` is not a file of the meal.
    public func files(meal: UUID) -> [URL] {
        let folder = folder(meal)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.map { folder.appending(path: $0) }
    }

    /// Every meal that has a folder, for the launch sweep (records design, `FileSweep`).
    public func mealsWithFiles() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: meals.path)) ?? []
        return names.compactMap(UUID.init(uuidString:))
    }

    private func folder(_ meal: UUID) -> URL {
        meals.appending(path: meal.uuidString, directoryHint: .isDirectory)
    }
}
