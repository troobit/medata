import Foundation
import GRDB
import MedataKit
import Platform
import Records
import WidgetShared
@testable import Glucose

/// A `Storage` with the app's schema in a temporary directory, the kind of `EventLog` the app
/// makes, and an ingestor over both. Removed when the test ends.
final class GlucoseDatabase {
    let directory = FileManager.default.temporaryDirectory.appending(path: "GlucoseTests-\(UUID())")
    let storage: Storage
    let log: EventLog
    let ingestor: GlucoseIngestor
    /// What the ingestor logs, and what each test gives the components it makes.
    let lines = LogLines()

    init() throws {
        storage = try Storage(directory: directory, schema: Schema.all)
        log = EventLog(storage: storage)
        ingestor = GlucoseIngestor(storage: storage, eventLog: log, log: lines.log)
    }

    deinit {
        try? storage.database.close()
        try? FileManager.default.removeItem(at: directory)
    }

    /// The synchronous forms, which an asynchronous test can call with a closure that is not sendable.
    @discardableResult
    func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// Every stored reading, in the order stored.
    func readings() throws -> [Reading] {
        try read { try log.readings(kind: nil, from: .distantPast, to: .distantFuture, in: $0) }.sorted { $0.seq < $1.seq }
    }

    func state() throws -> GlucoseState {
        try read(GlucoseState.read)
    }

    func disputedCount() throws -> Int {
        try read(GlucoseState.disputedCount)
    }

    /// The `seq` of every reading marked disputed.
    func disputed() throws -> Set<Int64> {
        try read { try Int64.fetchSet($0, sql: "SELECT reading_seq FROM glucose_reading WHERE disputed = 1") }
    }

    func exemptNextDelivery() throws {
        try write(GlucoseState.exemptNextDelivery)
    }

    @discardableResult
    func ingest(_ source: SourceID, _ readings: [IncomingReading], anchor: Data? = nil, writers: [HealthWriter] = []) throws -> IngestResult {
        try ingestor.ingest(Delivery(source: source, readings: readings, healthAnchor: anchor, healthWriters: writers))
    }

    func delete(_ seqs: Set<Int64>) throws {
        try write { db in
            let scope = DeletionScope.rows(events: [], readings: seqs)
            try GlucoseIngestor.noteDeletion(of: scope, log: log, in: db)
            try log.delete(scope, in: db)
        }
    }
}

/// 2027-01-15 08:00:00 UTC, a whole minute. Offsets of whole seconds from it are exact.
let base = Date(timeIntervalSince1970: 1_800_000_000)

func minutes(_ count: Double) -> TimeInterval { count * 60 }

func cgm(_ mmol: Double, at time: Date) -> IncomingReading {
    IncomingReading(point: GlucosePoint(time: time, mmol: mmol, provenance: .cgm, seq: nil))
}

func bgl(_ mmol: Double, at time: Date, sample: UUID? = nil) -> IncomingReading {
    IncomingReading(point: GlucosePoint(time: time, mmol: mmol, provenance: .bgl, seq: nil), healthSampleID: sample)
}

/// A repeatable source of random numbers (SplitMix64), so a property test that fails can be run again.
struct Seeded: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: UInt64) {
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
