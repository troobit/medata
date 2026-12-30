import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import MedataKit
import Training

/// `RecordDeletion`, `FileSweep` and `SchemaCatalogue` (records 1.5, 10.8–10.11).
@MainActor
final class RecordDeletionTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "RecordDeletionTests-\(UUID())")
    private let suite = "RecordDeletionTests-\(UUID())"
    private let storage: Storage
    private let log: EventLog
    private let artefacts: ArtefactStore
    private let developerMode: DeveloperMode
    private let collector = Collector()
    private let outbox = Outbox()
    private let spoken: SpokenRequestStore
    private let deletion: RecordDeletion
    private let time = Date(timeIntervalSince1970: 1_800_000_000)

    private var export: URL { directory.appending(path: "tmp/export", directoryHint: .isDirectory) }
    private var meals: URL { directory.appending(path: "meals", directoryHint: .isDirectory) }

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        artefacts = ArtefactStore(directory: directory)
        developerMode = DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite)))
        developerMode.register(collector)
        let outbox = outbox
        let spoken = SpokenRequestStore(storage: storage, developerMode: developerMode.reader)
        self.spoken = spoken
        deletion = RecordDeletion(
            storage: storage, log: log, artefacts: artefacts, developerMode: developerMode,
            exportDirectory: directory.appending(path: "tmp/export", directoryHint: .isDirectory),
            dropOutboxSnapshot: {
                spoken.cleanUp()
                outbox.drop()
            }
        )
    }

    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.appending(path: "meals").path)
        try? FileManager.default.removeItem(at: directory)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: SchemaCatalogue

    @Test func theCatalogueListsExactlyTheTablesOfTheSchema() throws {
        let tables = try read { db in
            try String.fetchSet(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
        }
        #expect(Set(SchemaCatalogue.tables.keys) == tables)
    }

    /// A settings table that referred to a record would lose rows to a deletion (10.10).
    @Test func noSettingsTableHasAForeignKeyToARecord() throws {
        for table in SchemaCatalogue.tables(.settings) {
            let owners = try read { db in
                try Row.fetchAll(db, sql: "PRAGMA foreign_key_list(\(table))").map { $0["table"] as String }
            }
            #expect(!owners.contains("event") && !owners.contains("reading"), "\(table)")
        }
    }

    // MARK: Deletion

    /// An emptied `records` table shows that it names its owner (10.8).
    @Test func deletingAllEmptiesEveryRecordsTableAndLeavesPresetsAndSettings() async throws {
        let presets = Presets(defaults: try #require(UserDefaults(suiteName: suite)))
        try presets.save(Preset(id: UUID(), name: "Toast", carbs: 30, protein: nil, fat: nil, alcohol: nil))
        let presetsBefore = presets.all()
        try insert(.meal)
        try insert(.intake)
        try insertReading()
        let settingsBefore = try settings()

        let count = try await deletion.delete(.all(upTo: try highWater()))

        #expect(count == 3)
        for table in SchemaCatalogue.tables(.records) {
            let rows = try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") }
            #expect(rows == 0, "\(table)")
        }
        #expect(try settings() == settingsBefore)
        #expect(presets.all() == presetsBefore)
        #expect(presetsBefore.count == 4)
    }

    @Test func aRecordThatArrivesAfterTheCountIsNotDeleted() async throws {
        try insert(.intake)
        let upTo = try highWater()
        let late = try insert(.intake)

        #expect(try await deletion.delete(.all(upTo: upTo)) == 1)

        #expect(try read { try self.log.event(late.id, in: $0) } == late)
    }

    @Test func aDeletionThatFailsRemovesNoRecordAndNoFile() async throws {
        let meal = try insert(.meal)
        try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        try insertReading()
        try await storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse BEFORE DELETE ON reading BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let scope = DeletionScope.all(upTo: try highWater())

        await #expect(throws: DatabaseError.self) {
            try await self.deletion.delete(scope)
        }
        await deletion.settled()

        #expect(try read { try self.log.count(scope, in: $0) } == 2)
        #expect(artefacts.url(meal: meal.id, name: "rgb.heic") != nil)
        #expect(outbox.drops == 0)
    }

    /// Freed pages are overwritten and the checkpoint empties the write-ahead log (10.8).
    @Test func afterTheCheckpointADeletedRecordsTextIsInNeitherTheDatabaseFileNorItsLog() async throws {
        let text = "zq-distinctive-\(UUID().uuidString)"
        let event = try insert(.intake, mark: text)
        try insert(.intake, mark: "kept")
        let file = directory.appending(path: "medata.sqlite")
        let wal = URL(filePath: file.path + "-wal")
        #expect(try Data(contentsOf: file).contains(text) || Data(contentsOf: wal).contains(text))

        try await deletion.delete(.rows(events: [event.seq], readings: []))
        await deletion.settled()

        #expect(try !Data(contentsOf: file).contains(text))
        #expect(try !Data(contentsOf: wal).contains(text))
        #expect(try Data(contentsOf: file).contains("kept"))
    }

    // MARK: Files (10.9)

    @Test func aDeletedMealsFilesAndTheCopiesMadeForSharingAreRemoved() async throws {
        let deleted = try insert(.meal)
        let kept = try insert(.meal, at: time + 60)
        for meal in [deleted, kept] {
            try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        }
        try FileManager.default.createDirectory(at: export.appending(path: "stage"), withIntermediateDirectories: true)
        try Data("archive".utf8).write(to: export.appending(path: "medata-export.zip"))

        try await deletion.delete(.rows(events: [deleted.seq], readings: []))
        await deletion.settled()

        #expect(artefacts.mealsWithFiles() == [kept.id])
        #expect(collector.deleted == [deleted.id])
        #expect(!FileManager.default.fileExists(atPath: export.path))
        #expect(outbox.drops == 1)
    }

    @Test func aFileRemovalThatFailsIsNotAFailedDeletionAndTheSweepCompletesIt() async throws {
        let meal = try insert(.meal)
        try artefacts.write(Data("image".utf8), meal: meal.id, name: "rgb.heic")
        // Nothing can be removed from a folder that cannot be written to.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: meals.path)

        #expect(try await deletion.delete(.rows(events: [meal.seq], readings: [])) == 1)
        await deletion.settled()

        #expect(try read { try self.log.event(meal.id, in: $0) } == nil)
        #expect(artefacts.mealsWithFiles() == [meal.id])

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: meals.path)
        await FileSweep(storage: storage, log: log, artefacts: artefacts).run()

        #expect(artefacts.mealsWithFiles().isEmpty)
    }

    @Test func theSweepRemovesAFolderWrittenForARecordAlreadyDeletedAndKeepsAStoredMeals() async throws {
        let stored = try insert(.meal)
        let gone = UUID()
        try artefacts.write(Data("image".utf8), meal: stored.id, name: "rgb.heic")
        try artefacts.write(Data("image".utf8), meal: gone, name: "rgb.heic")

        await FileSweep(storage: storage, log: log, artefacts: artefacts).run()

        #expect(artefacts.mealsWithFiles() == [stored.id])
    }

    /// The request developer mode kept of a spoken record goes with the record (voice 7.2).
    @Test(arguments: [true, false])
    func deletingARecordRemovesItsKeptRequest(developerModeStaysOn: Bool) async throws {
        developerMode.isOn = true
        let (gone, kept) = (try insert(.intake), try insert(.insulin))
        try insertReading()
        func request(_ ref: RecordRef?) -> SpokenRequestRecord {
            let request = SpokenRequestRecord(at: time, route: .siri, request: "dose", received: [:], record: ref, outcome: ref == nil ? .failed : .recorded)
            spoken.keep(request)
            return request
        }
        let (ofGone, ofReading) = (request(.event(gone.id)), request(.reading(1)))
        let rest = [request(.event(kept.id)), request(nil)]
        developerMode.isOn = developerModeStaysOn

        try await deletion.delete(.rows(events: [gone.seq], readings: [1]))
        await deletion.settled()

        let left = Set(spoken.whole().map(\.id))
        #expect(left == Set(rest.map(\.id)) && !left.contains(ofGone.id) && !left.contains(ofReading.id))
    }

    // MARK: Helpers

    @discardableResult
    private func insert(_ type: EventType, at time: Date? = nil, mark: String? = nil) throws -> Event {
        try storage.database.write { db in
            try log.insert(EventDraft(type: type, time: time ?? self.time, value: 1, mark: mark), in: db)
        }
    }

    private func insertReading() throws {
        _ = try storage.database.write { db in
            try log.insert([ReadingDraft(time: time, value: 6.2, kind: "cgm", mark: "sensor")], in: db)
        }
    }

    /// The synchronous read, which an asynchronous test would otherwise have to await.
    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    private func highWater() throws -> HighWater {
        try read { try log.highWater(in: $0) }
    }

    /// Every row of every `settings` table.
    private func settings() throws -> [String: [Row]] {
        try read { db in
            var rows: [String: [Row]] = [:]
            for table in SchemaCatalogue.tables(.settings) {
                rows[table] = try Row.fetchAll(db, sql: "SELECT * FROM \(table)").map { $0.copy() }
            }
            return rows
        }
    }
}

/// What developer mode's collectors were asked to delete.
private final class Collector: DeveloperCollector {
    private let meals = Mutex<[UUID]>([])
    var deleted: [UUID] { meals.withLock { $0 } }

    func collectedBytes() -> Int64 { 0 }
    func delete(meal: UUID) throws { meals.withLock { $0.append(meal) } }
    func deleteAll() throws {}
}

/// Stands for training's outbox.
private final class Outbox: Sendable {
    private let count = Mutex(0)
    var drops: Int { count.withLock { $0 } }

    func drop() { count.withLock { $0 += 1 } }
}

private extension Data {
    func contains(_ text: String) -> Bool {
        range(of: Data(text.utf8)) != nil
    }
}
