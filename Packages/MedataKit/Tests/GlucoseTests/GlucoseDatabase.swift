import Foundation
import GRDB
import Platform
@testable import Glucose
@testable import Records
import WidgetShared

/// A `Storage` holding the Records and Glucose schemas in a temporary directory, with the app's
/// kind of `EventLog` and an ingestor over them. Removed when the test ends.
final class GlucoseDatabase {
    static let zone = TimeZone(identifier: "Asia/Kolkata")!

    let directory = FileManager.default.temporaryDirectory.appending(path: "GlucoseTests-\(UUID())")
    let storage: Storage
    let log: EventLog
    let ingestor: GlucoseIngestor
    /// The `glucose` log lines of the ingestor, and of any source a test builds with `lines.log`.
    let lines = LogLines()

    init() throws {
        storage = try Storage(directory: directory, schema: [EventLog.schema, GlucoseSchema.create])
        log = EventLog(storage: storage, zone: { Self.zone })
        ingestor = GlucoseIngestor(storage: storage, eventLog: log, log: lines.log)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    var database: DatabasePool { storage.database }

    @discardableResult
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try database.read(value)
    }

    @discardableResult
    func ingest(_ source: SourceID, _ points: [GlucosePoint]) throws -> IngestResult {
        try ingestor.ingest(Delivery(source: source, readings: points.map { IncomingReading(point: $0) }))
    }

    // MARK: What is stored

    /// Every stored reading, in the order stored.
    func readings() throws -> [Reading] {
        try read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM reading ORDER BY seq").map(Reading.init(row:))
        }
    }

    func disputed() throws -> Set<Int64> {
        try read { try Int64.fetchSet($0, sql: "SELECT reading_seq FROM glucose_reading WHERE disputed = 1") }
    }

    func disputedCount() throws -> Int {
        try read { try Int.fetchOne($0, sql: "SELECT count(*) FROM glucose_reading WHERE disputed = 1") ?? 0 }
    }

    func deliveredThrough() throws -> Date? {
        try read { db in
            try Int64.fetchOne(db, sql: "SELECT cgm_delivered_through FROM glucose_state WHERE id = 1").map(Date.init(milliseconds:))
        }
    }

    func isExempt() throws -> Bool {
        try read { try Bool.fetchOne($0, sql: "SELECT exempt_next_delivery FROM glucose_state WHERE id = 1") ?? false }
    }

    func healthAnchor() throws -> Data? {
        try read { try Data.fetchOne($0, sql: "SELECT health_anchor FROM glucose_state WHERE id = 1") }
    }

    func writers() throws -> [HealthWriter] {
        try read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM glucose_health_writer ORDER BY bundle_id").map { row in
                HealthWriter(bundleID: row["bundle_id"], name: row["name"], provenance: Provenance(rawValue: row["provenance"])!)
            }
        }
    }

    /// Every row of every table the ingestor writes, to compare two states whole.
    func everything() throws -> [[Row]] {
        try read { db in
            try ["reading ORDER BY seq", "glucose_reading ORDER BY reading_seq", "glucose_state", "glucose_health_writer ORDER BY bundle_id"]
                .map { try Row.fetchAll(db, sql: "SELECT * FROM \($0)") }
        }
    }

    /// Makes every write that meets `condition` fail, on the writer's connection: a temporary
    /// trigger is in no file and lasts as long as the connection.
    func refuse(_ operation: String, on table: String, when condition: String = "1") throws {
        try write { db in
            try db.execute(sql: """
                CREATE TEMP TRIGGER refuse_\(operation.lowercased())_\(table) BEFORE \(operation) ON \(table)
                WHEN \(condition) BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
    }
}

/// A whole minute. Offsets of whole seconds from it are exact.
let base = Date(timeIntervalSince1970: 1_800_000_000)

func at(_ minutes: Double, seconds: Double = 0) -> Date {
    base.addingTimeInterval(minutes * 60 + seconds)
}

func cgm(_ time: Date, _ mmol: Double) -> GlucosePoint {
    GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: nil)
}

func bgl(_ time: Date, _ mmol: Double) -> GlucosePoint {
    GlucosePoint(time: time, mmol: mmol, provenance: .bgl, seq: nil)
}

/// A seeded generator, so a failing property case can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
