import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import MedataKit

/// `RecordDeletion`, `FileSweep` and `SchemaCatalogue` against the real schema list in a temporary
/// directory (records 10.8–10.11).
@MainActor
final class RecordDeletionTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "RecordDeletionTests-\(UUID())")
    private let t0 = Date(timeIntervalSince1970: 1_765_000_000)
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let developerMode: DeveloperMode
    private let collector = Collector()
    private let outbox = Outbox()
    private let exportDirectory: URL

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all + [Self.refuse])
        log = EventLog(storage: storage, zone: { .gmt })
        artefacts = ArtefactStore(directory: directory)
        developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: "RecordDeletionTests-\(UUID())")))
        developerMode.register(collector)
        exportDirectory = directory.appending(path: "tmp-export", directoryHint: .isDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A meal whose value is 99 cannot be deleted, so a test can make a deletion fail.
    private nonisolated static func refuse(_ db: Database) throws {
        try db.execute(sql: "CREATE TRIGGER refuse BEFORE DELETE ON event WHEN OLD.value = 99 BEGIN SELECT RAISE(ABORT, 'refused'); END")
    }

    // MARK: Helpers

    private var deletion: RecordDeletion {
        let outbox = outbox
        return RecordDeletion(
            log: log, artefacts: artefacts, developerMode: developerMode, exportDirectory: exportDirectory,
            dropOutboxSnapshot: { outbox.drop() }
        )
    }

    /// GRDB's synchronous `write` and `read`, which an `async` test would otherwise not reach.
    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    @discardableResult
    private func event(_ type: EventType, value: Double = 30, detail: Detail = [:]) throws -> Event {
        try write { try log.insert(EventDraft(type: type, time: t0, value: value, mark: "manual", detail: detail), in: $0) }
    }

    @discardableResult
    private func reading() throws -> Reading {
        try write { db in
            try #require(try log.insert([ReadingDraft(time: t0, value: 6.2, kind: "cgm", mark: "libre")], in: db).first)
        }
    }

    /// A meal with two artefact files.
    private func meal(value: Double = 40) throws -> Event {
        let meal = try event(.meal, value: value)
        try artefacts.write(Data("image".utf8), meal: meal.id, name: "image.heic")
        try artefacts.write(Data("depth".utf8), meal: meal.id, name: "depth.bin")
        return meal
    }

    private func folder(_ meal: UUID) -> URL {
        directory.appending(path: "meals/\(meal.uuidString)", directoryHint: .isDirectory)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func rowCount(_ table: String) throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)") ?? 0 }
    }

    // MARK: SchemaCatalogue (10.10)

    @Test func theCatalogueListsExactlyTheTablesInTheDatabase() throws {
        let tables = try read { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        #expect(Set(tables) == Set(SchemaCatalogue.tables.keys))
    }

    @Test func noSettingsTableHasAForeignKeyToARecord() throws {
        for (table, role) in SchemaCatalogue.tables where role == .settings {
            let targets = try read { try String.fetchAll($0, sql: "SELECT \"table\" FROM pragma_foreign_key_list(?)", arguments: [table]) }
            #expect(!targets.contains("event") && !targets.contains("reading"), "\(table) refers to \(targets)")
        }
    }

    /// Deleting every record empties every `records` table, which shows that each names its owner,
    /// and leaves the presets and every `settings` table as they were (10.8, 10.10).
    @Test func deletingEverythingEmptiesEveryRecordsTableAndLeavesTheSettings() async throws {
        let suite = "RecordDeletionTests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let presets = Presets(defaults: defaults)
        try presets.save(Preset(name: "Toast", carbs: 30))
        let presetsBefore = presets.all()
        let settings = SchemaCatalogue.tables.filter { $0.value == .settings }.keys.sorted()
        let settingsBefore = try read { db in try settings.map { try Row.fetchAll(db, sql: "SELECT * FROM \($0)") } }

        try event(.intake)
        try event(.meal)
        try reading()
        let upTo = try read { try log.highWater(in: $0) }
        let (count, cleanUp) = try await deletion.commit(.all(upTo: upTo))
        await cleanUp.value

        #expect(count == 3)
        for (table, role) in SchemaCatalogue.tables where role == .records {
            #expect(try rowCount(table) == 0, "\(table) is empty")
        }
        #expect(try read { db in try settings.map { try Row.fetchAll(db, sql: "SELECT * FROM \($0)") } } == settingsBefore)
        #expect(Presets(defaults: defaults).all() == presetsBefore)
    }

    // MARK: Deleted content (10.8)

    /// After the deletion's checkpoint, a deleted record's text is in neither the database file
    /// nor its write-ahead log.
    @Test func aDeletedRecordsTextIsGoneFromTheDatabaseFileAndItsLog() async throws {
        let text = "distinctive-\(UUID().uuidString)"
        let gone = try event(.intake, detail: ["note": .string(text)])
        try event(.intake)
        let files = ["medata.sqlite", "medata.sqlite-wal"].map { directory.appending(path: $0) }
        let bytes = { try files.filter(self.exists).map { try Data(contentsOf: $0) } }
        #expect(try bytes().contains { $0.range(of: Data(text.utf8)) != nil }, "the text is stored before the deletion")

        let (count, cleanUp) = try await deletion.commit(.rows(events: [gone.seq], readings: []))
        await cleanUp.value

        #expect(count == 1)
        #expect(try bytes().allSatisfy { $0.range(of: Data(text.utf8)) == nil })
        #expect(try rowCount("event") == 1)
    }

    // MARK: Files (10.9)

    /// The deleted meal's files and what developer mode collected about it are removed after the
    /// commit, with `tmp/export/` and the outbox's snapshot; another meal keeps its files.
    @Test func aDeletionRemovesTheMealsFilesAndEveryCopy() async throws {
        let gone = try meal()
        let kept = try meal()
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: exportDirectory.appending(path: "medata-export.zip"))

        let (count, cleanUp) = try await deletion.commit(.rows(events: [gone.seq], readings: []))
        await cleanUp.value

        #expect(count == 1)
        #expect(!exists(folder(gone.id)) && exists(folder(kept.id)))
        #expect(collector.deleted == [gone.id])
        #expect(!exists(exportDirectory))
        #expect(outbox.drops == 1)
    }

    @Test func aDeletionWithNoExportFolderRemovesTheRest() async throws {
        let gone = try meal()
        let (_, cleanUp) = try await deletion.commit(.all(upTo: try read { try log.highWater(in: $0) }))
        await cleanUp.value
        #expect(!exists(folder(gone.id)) && outbox.drops == 1)
    }

    /// A meal folder that could not be removed after the commit is removed by the next sweep, with a
    /// folder left for a meal that was never stored; a stored meal's folder stays.
    @Test func aFileRemovalThatFailsIsCompletedByTheSweep() async throws {
        let gone = try meal()
        let kept = try meal()
        let orphan = UUID()
        try artefacts.write(Data("image".utf8), meal: orphan, name: "image.heic")
        let locked = folder(gone.id).path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }

        let (count, cleanUp) = try await deletion.commit(.rows(events: [gone.seq], readings: []))
        await cleanUp.value
        #expect(count == 1 && exists(folder(gone.id)), "the removal failed and the deletion stands")

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        await FileSweep(log: log, artefacts: artefacts).run()
        #expect(!exists(folder(gone.id)) && !exists(folder(orphan)))
        #expect(exists(folder(kept.id)))
    }

    // MARK: Failure (1.5, 10.11)

    @Test func aFailedDeletionRemovesNoRowAndNoFile() async throws {
        let first = try meal()
        let refused = try meal(value: 99)
        try reading()
        let upTo = try read { try log.highWater(in: $0) }

        await #expect(throws: DatabaseError.self) { try await self.deletion.delete(.all(upTo: upTo)) }
        #expect(try rowCount("event") == 2 && rowCount("reading") == 1)
        #expect(exists(folder(first.id)) && exists(folder(refused.id)))
        #expect(collector.deleted.isEmpty && outbox.drops == 0)
    }
}

/// A developer-mode collector that records the meals it was asked to forget.
private final class Collector: DeveloperCollector {
    private let meals = Mutex<[UUID]>([])
    var deleted: [UUID] { meals.withLock { $0 } }
    func collectedBytes() -> Int64 { 0 }
    func delete(meal: UUID) throws { meals.withLock { $0.append(meal) } }
    func deleteAll() throws {}
}

private final class Outbox: Sendable {
    private let count = Mutex(0)
    var drops: Int { count.withLock { $0 } }
    func drop() { count.withLock { $0 += 1 } }
}
