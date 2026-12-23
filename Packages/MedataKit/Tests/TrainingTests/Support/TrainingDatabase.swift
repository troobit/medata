import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Synchronization
@testable import Estimation
@testable import Training

/// A database in a temporary directory with the app's whole schema, and what writes to it. The
/// directory is removed when the test ends.
final class TrainingDatabase: Sendable {
    let directory = FileManager.default.temporaryDirectory.appending(path: "TrainingTests-\(UUID())", directoryHint: .isDirectory)
    let storage: Storage
    let log: EventLog
    let meals: MealStore
    let recorder: MealRecorder
    let entries: EstimationLogStore
    let weighed: WeighedStore
    let lines = Lines()
    /// Those of `lines` that tell of a failure.
    let errors = Lines()

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        let artefacts = ArtefactStore(directory: directory)
        meals = MealStore(storage: storage, log: log, artefacts: artefacts, foods: TestFoods.database)
        recorder = MealRecorder(storage: storage, meals: meals, artefacts: artefacts)
        entries = EstimationLogStore(storage: storage)
        weighed = WeighedStore(storage: storage)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var training: Log {
        Log(category: "training") { [lines, errors] level, line in
            lines.add(line)
            if level == .error { errors.add(line) }
        }
    }

    // The synchronous overloads, for tests that are asynchronous.
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    func count(_ table: String) throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    func row(_ table: String) throws -> Row? {
        try read { try Row.fetchOne($0, sql: "SELECT * FROM \(table)") }
    }

    func insertEvent(_ id: UUID) throws {
        try write { _ = try log.insert(EventDraft(id: id, type: .meal, time: TestAttempt.takenAt), in: $0) }
    }

    func deleteEvent(_ id: UUID) throws {
        try write { try $0.execute(sql: "DELETE FROM event WHERE id = ?", arguments: [id.uuidString]) }
    }

    /// Makes every insert into a table fail, as long as the connection lives.
    func refuseInserts(into table: String) throws {
        try storage.database.writeWithoutTransaction { db in
            try db.execute(sql: "CREATE TEMP TRIGGER refuse_\(table) BEFORE INSERT ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
    }
}

/// The log lines written, in order.
final class Lines: Sendable {
    private let held = Mutex<[String]>([])

    func add(_ line: String) {
        held.withLock { $0.append(line) }
    }

    var all: [String] {
        held.withLock { $0 }
    }
}
