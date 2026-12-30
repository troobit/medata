import Estimation
import Foundation
import GRDB
import Records
import Training

/// What a pull reads of the phone's database, from the copy it took of it.
struct Snapshot {
    /// One attempt of the phone's log. `text` is the entry as the phone wrote it; `entry` is
    /// nothing where this build of the tool cannot read it.
    struct LogRow {
        var attempt: UUID
        var time: Date
        var result: AttemptResult?
        var path: CapturePath?
        var text: String
        var entry: EstimationLogEntry?
    }

    /// Of the database itself, which changes only when it is made anew.
    var databaseID: UUID?
    /// The identity of every event: a meal that is not among them has been deleted.
    var events: Set<UUID>
    /// The number of every glucose reading.
    var readings: Set<Int64>
    var log: [LogRow]
    var weighed: [WeighedRecord]
    /// By meal, in the order they were made.
    var corrections: [UUID: [Correction]]
    var remoteAnswers: [UUID: RemoteRecord]
    /// How many values were written by a build whose form of them this tool cannot read.
    var unreadable: Int

    /// Refuses a file that is damaged, and one whose tables differ from those this tool reads.
    /// Nothing is written to the file or beside it.
    init(contentsOf file: URL, buildStamp: String) throws {
        var configuration = Configuration()
        configuration.readonly = true
        let isWhole = try? DatabaseQueue(path: file.path(percentEncoded: false), configuration: configuration)
            .read { try String.fetchAll($0, sql: "PRAGMA integrity_check") == ["ok"] }
        guard isWhole == true else { throw Refusal("the database snapshot fails its integrity check; nothing added") }

        self = try DatabaseQueue(path: file.path(percentEncoded: false), configuration: configuration).read { db in
            guard try Self.definitions(in: db) == Self.expected() else {
                throw Refusal("the phone's build \(buildStamp) keeps other tables than this medata reads; nothing added")
            }
            return try Snapshot(db)
        }
    }

    func holds(_ record: RecordRef) -> Bool {
        switch record {
        case .event(let id): events.contains(id)
        case .reading(let seq): readings.contains(seq)
        }
    }

    private init(_ db: Database) throws {
        var unreadable = 0
        /// Nothing, and counted, where the value has a form this tool does not know.
        func read<Value>(_ value: () throws -> Value) -> Value? {
            let value = try? value()
            if value == nil { unreadable += 1 }
            return value
        }

        databaseID = try UUID.fetchOne(db, sql: "SELECT database_id FROM training_meta")
        events = try UUID.fetchSet(db, sql: "SELECT id FROM event")
        readings = try Int64.fetchSet(db, sql: "SELECT seq FROM reading")
        log = try Row.fetchAll(db, sql: "SELECT * FROM estimation_log").map { row in
            let text: String = row["entry"]
            return LogRow(
                attempt: row["attempt"], time: Date(milliseconds: row["time"]), result: AttemptResult(rawValue: row["result"]),
                path: CapturePath(rawValue: row["path"]), text: text, entry: read { try JSONDecoder().decode(EstimationLogEntry.self, from: Data(text.utf8)) }
            )
        }
        weighed = try Row.fetchAll(db, sql: "SELECT * FROM weighed_record").compactMap { row in read { try Stored(row: row).value } }
        let changes = try Row.fetchAll(db, sql: "SELECT * FROM meal_correction ORDER BY event, sequence")
        corrections = Dictionary(grouping: changes) { $0["event"] as UUID }.compactMapValues { rows in read { try rows.map(Self.correction) } }
        remoteAnswers = try Row.fetchAll(db, sql: "SELECT * FROM meal_remote").reduce(into: [:]) { answers, row in
            answers[row["event"]] = read { try Stored(row: row).value }
        }
        self.unreadable = unreadable
    }

    private static func correction(_ row: Row) throws -> Correction {
        let author: String = row["author"]
        return Correction(
            id: row["id"], at: Date(milliseconds: row["at"]), author: author == "user" ? .user : .model(identifier: author),
            change: try JSONDecoder().decode(Change.self, from: Data((row["payload"] as String).utf8))
        )
    }

    /// The tables read, as the modules that own them create them.
    private static func expected() throws -> [String: String] {
        try DatabaseQueue().write { db in
            try EventLog.schema(db)
            try EstimationSchema.create(db)
            try TrainingSchema.create(db)
            return try definitions(in: db)
        }
    }

    private static func definitions(in db: Database) throws -> [String: String] {
        let tables = ["event", "reading", "estimation_log", "weighed_record", "meal_correction", "meal_remote", "training_meta"]
        let rows = try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'table'")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["name"], $0["sql"]) }).filter { tables.contains($0.key) }
    }
}

/// A type of the phone's modules, read from a row whose columns are its members in snake case.
private struct Stored<Value: Decodable>: FetchableRecord, Decodable {
    static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy { .millisecondsSince1970 }

    var value: Value

    init(from decoder: any Decoder) throws {
        value = try Value(from: decoder)
    }
}
