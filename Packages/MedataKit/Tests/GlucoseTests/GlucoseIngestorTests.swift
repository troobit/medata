import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Testing
@testable import Glucose
import WidgetShared

/// `GlucoseSchema` and `GlucoseIngestor` (glucose 1.1–1.4, 2.1–2.5, 3.3, 7.1, 7.2, 7.4).
struct GlucoseIngestorTests {
    let db: GlucoseDatabase

    init() throws {
        db = try GlucoseDatabase()
    }

    // MARK: Schema

    @Test func theSchemaCreatesTheThreeTablesAndTheOneStateRow() throws {
        let tables = try db.read { db in
            try ["glucose_reading", "glucose_state", "glucose_health_writer"].map { try db.tableExists($0) }
        }
        #expect(tables == [true, true, true])
        let ids = try db.read { try Int64.fetchAll($0, sql: "SELECT id FROM glucose_state") }
        #expect(ids == [1])
        #expect(try db.deliveredThrough() == nil)
        #expect(try db.isExempt() == false)
        #expect(try db.healthAnchor() == nil)
    }

    @Test func theCatalogueMarksTheReadingRowsRecordsAndTheRestInternal() {
        #expect(SchemaCatalogue.tables["glucose_reading"] == .records)
        #expect(SchemaCatalogue.tables["glucose_state"] == .internal)
        #expect(SchemaCatalogue.tables["glucose_health_writer"] == .internal)
    }

    // MARK: One reading a minute (2.1, 2.2)

    @Test(arguments: [SourceID.libreLinkUp, .sensor, .appleHealth])
    func theFirstReadingForAMinuteIsStored(source: SourceID) throws {
        let result = try db.ingest(source, [cgm(at(0, seconds: 10), 6.2)])
        #expect(result == IngestResult(stored: 1, refused: 0, disputed: 0))
        let stored = try db.readings()
        #expect(stored.count == 1)
        #expect(stored.first?.kind == "cgm")
        #expect(stored.first?.value == 6.2)
        #expect(stored.first?.time == at(0, seconds: 10))
        #expect(stored.first?.mark == source.rawValue)
    }

    static let sourcePairs: [(SourceID, SourceID)] = {
        let sources: [SourceID] = [.libreLinkUp, .sensor, .appleHealth]
        return sources.flatMap { first in sources.map { (first, $0) } }
    }()

    @Test(arguments: sourcePairs)
    func aSecondReadingForTheMinuteIsRefusedWhicheverSourceSentIt(first: SourceID, second: SourceID) throws {
        // Both belong to the minute at 0: one 20 seconds before it, one 25 seconds after.
        try db.ingest(first, [cgm(at(0, seconds: -20), 6.0)])
        let before = try db.readings()
        let result = try db.ingest(second, [cgm(at(0, seconds: 25), 6.1)])
        #expect(result == IngestResult(stored: 0, refused: 1, disputed: 0))
        #expect(try db.readings() == before)
    }

    @Test func readingsInNeighbouringMinutesAreEachStored() throws {
        // 29.999 seconds after the minute belongs to it; 30 seconds after belongs to the next.
        try db.ingest(.sensor, [cgm(at(0), 6.0), cgm(at(0, seconds: 30), 6.1), cgm(at(0, seconds: 89.999), 6.2)])
        #expect(try db.readings().map(\.value) == [6.0, 6.1])
    }

    @Test func aSecondReadingForOneMinuteInTheSameDeliveryMeetsTheFirstAsStored() throws {
        // Sorted by time first: the earlier is stored, whatever order the delivery has.
        let result = try db.ingest(.libreLinkUp, [cgm(at(0, seconds: 25), 7.0), cgm(at(0, seconds: -20), 6.0)])
        #expect(result == IngestResult(stored: 1, refused: 1, disputed: 1))
        let stored = try db.readings()
        #expect(stored.map(\.value) == [6.0])
        #expect(stored.map(\.time) == [at(0, seconds: -20)])
        #expect(try db.disputed() == Set(stored.map(\.seq)))
    }

    // MARK: Disputed (2.3)

    @Test(arguments: [(5.1, 5.4, false), (5.4, 5.1, false), (6.0, 6.3, false), (5.1, 5.5, true), (5.5, 5.1, true), (6.0, 6.4, true)])
    func aRefusedReadingMoreThanThreeTenthsAwayMarksTheStoredOneDisputed(stored: Double, refused: Double, disputed: Bool) throws {
        // 5.4 − 5.1 is 0.30000000000000071 in binary: compared in tenths, it is 3.
        try db.ingest(.appleHealth, [cgm(at(0), stored)])
        let result = try db.ingest(.sensor, [cgm(at(0, seconds: 5), refused)])
        #expect(result.disputed == (disputed ? 1 : 0))
        #expect(try db.disputedCount() == (disputed ? 1 : 0))
        #expect(try db.readings().map(\.value) == [stored])
    }

    // MARK: bgl (2.4, 2.5)

    @Test func aBglReadingIsNeverMatchedAgainstACgmReading() throws {
        try db.ingest(.sensor, [cgm(at(0), 6.0)])
        try db.ingest(.appleHealth, [bgl(at(0, seconds: 5), 9.0)])
        try db.ingest(.appleHealth, [bgl(at(1), 9.0)])
        try db.ingest(.libreLinkUp, [cgm(at(1, seconds: 5), 6.1)])
        #expect(try db.readings().map(\.kind) == ["cgm", "bgl", "bgl", "cgm"])
        #expect(try db.disputedCount() == 0)
    }

    @Test func anAppleHealthBglReadingIsStoredOncePerSample() throws {
        let sample = UUID()
        let reading = IncomingReading(point: bgl(at(0), 5.5), healthSampleID: sample)
        let first = try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [reading, reading]))
        let second = try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [reading]))
        #expect(first == IngestResult(stored: 1, refused: 1, disputed: 0))
        #expect(second == IngestResult(stored: 0, refused: 1, disputed: 0))
        // Another sample at the same time and value is another reading.
        try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [IncomingReading(point: bgl(at(0), 5.5), healthSampleID: UUID())]))
        #expect(try db.readings().count == 2)
        let samples = try db.read { try String.fetchSet($0, sql: "SELECT health_sample_id FROM glucose_reading") }
        #expect(samples.contains(sample.uuidString))
    }

    // MARK: Delivered through (7.1, 7.2)

    @Test(arguments: [SourceID.libreLinkUp, .sensor])
    func readingsAtOrBeforeTheDeliveredThroughTimeAreDroppedAndNotCompared(source: SourceID) throws {
        try db.ingest(.libreLinkUp, [cgm(at(0), 6.0), cgm(at(5), 6.5)])
        #expect(try db.deliveredThrough() == at(5))
        // At 5 is at the time, 3 is before it; 3 is a minute that holds nothing, 0 one that holds
        // a reading far from this one. Neither is stored or compared.
        let result = try db.ingest(source, [cgm(at(3), 7.0), cgm(at(0, seconds: 10), 9.9), cgm(at(5), 9.9), cgm(at(6), 7.2)])
        #expect(result == IngestResult(stored: 1, refused: 0, disputed: 0))
        #expect(try db.readings().map(\.value) == [6.0, 6.5, 7.2])
        #expect(try db.disputedCount() == 0)
    }

    @Test func appleHealthIsNotHeldToTheDeliveredThroughTime() throws {
        try db.ingest(.libreLinkUp, [cgm(at(5), 6.5)])
        try db.ingest(.appleHealth, [cgm(at(3), 7.0)])
        #expect(try db.readings().map(\.value) == [6.5, 7.0])
        #expect(try db.deliveredThrough() == at(5))
    }

    @Test(arguments: [SourceID.libreLinkUp, .sensor])
    func anExemptDeliveryStoresOlderReadingsAndClearsTheExemption(source: SourceID) throws {
        try db.ingest(.libreLinkUp, [cgm(at(10), 6.0)])
        try db.ingestor.exemptNextDelivery()
        #expect(try db.isExempt())
        try db.ingest(source, [cgm(at(2), 5.0), cgm(at(10, seconds: 5), 9.0)])
        #expect(try db.readings().map(\.value) == [6.0, 5.0])
        #expect(try db.disputedCount() == 1)
        #expect(try db.isExempt() == false)
        try db.ingest(source, [cgm(at(4), 5.2)])
        #expect(try db.readings().map(\.value) == [6.0, 5.0])
    }

    @Test func anEmptyDeliveryLeavesTheExemptionForTheFirstThatCarriesReadings() throws {
        try db.ingest(.libreLinkUp, [cgm(at(10), 6.0)])
        try db.ingestor.exemptNextDelivery()
        try db.ingest(.libreLinkUp, [])
        #expect(try db.isExempt())
        try db.ingest(.libreLinkUp, [cgm(at(2), 5.0)])
        #expect(try db.readings().map(\.value) == [6.0, 5.0])
    }

    @Test func theDeliveredThroughTimeMovesToTheLatestInTheDeliveryAsItArrived() throws {
        try db.ingest(.appleHealth, [cgm(at(20), 6.0)])
        // Refused for its minute, the reading still moves the time.
        try db.ingest(.sensor, [cgm(at(20, seconds: 10), 6.1), cgm(at(1), 5.0)])
        #expect(try db.deliveredThrough() == at(20, seconds: 10))
        // Dropped readings older than the time leave it where it is; it never moves back.
        try db.ingest(.libreLinkUp, [cgm(at(4), 5.0)])
        #expect(try db.deliveredThrough() == at(20, seconds: 10))
        try db.ingestor.exemptNextDelivery()
        try db.ingest(.libreLinkUp, [cgm(at(8), 5.0)])
        #expect(try db.deliveredThrough() == at(20, seconds: 10))
    }

    @Test func appleHealthStoresItsAnchorAndWriters() throws {
        let anchor = Data([1, 2, 3])
        let writer = HealthWriter(bundleID: "com.example.meter", name: "Meter", provenance: .bgl)
        try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [], healthAnchor: anchor, healthWriters: [writer]))
        #expect(try db.healthAnchor() == anchor)
        #expect(try db.writers() == [writer])
        // A writer already listed keeps the provenance the user set; its name follows the source.
        let renamed = HealthWriter(bundleID: "com.example.meter", name: "Meter 2", provenance: .cgm)
        try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [], healthAnchor: Data([4]), healthWriters: [renamed]))
        #expect(try db.healthAnchor() == Data([4]))
        #expect(try db.writers() == [HealthWriter(bundleID: "com.example.meter", name: "Meter 2", provenance: .bgl)])
    }

    // MARK: Unrecognised and rollback (3.3)

    @Test(arguments: [Double.nan, .infinity, -.infinity, 0, -1])
    func oneUnrecognisedValueStoresNothing(value: Double) throws {
        try db.ingest(.libreLinkUp, [cgm(at(0), 6.0)])
        let before = try db.everything()
        #expect(throws: SourceFailure.unrecognised) {
            try db.ingest(.libreLinkUp, [cgm(at(5), 6.1), cgm(at(6), value), cgm(at(7), 6.3)])
        }
        #expect(try db.everything() == before)
    }

    @Test func anUnrecognisedTimeStoresNothing() throws {
        let before = try db.everything()
        let bad = GlucosePoint(time: Date(timeIntervalSince1970: .nan), mmol: 6.0, provenance: .cgm, seq: nil)
        #expect(throws: SourceFailure.unrecognised) {
            try db.ingest(.sensor, [cgm(at(5), 6.1), bad])
        }
        #expect(try db.everything() == before)
    }

    @Test func aThrowPartWayRollsBackReadingsAnchorAndWritersTogether() throws {
        try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [], healthAnchor: Data([1]), healthWriters: []))
        let before = try db.everything()
        // Writers are written last, after the readings and the anchor.
        try db.refuse("INSERT", on: "glucose_health_writer")
        let delivery = Delivery(
            source: .appleHealth,
            readings: [IncomingReading(point: cgm(at(0), 6.0)), IncomingReading(point: bgl(at(1), 5.0), healthSampleID: UUID())],
            healthAnchor: Data([2]),
            healthWriters: [HealthWriter(bundleID: "com.example.meter", name: "Meter", provenance: .cgm)]
        )
        #expect(throws: DatabaseError.self) { try db.ingestor.ingest(delivery) }
        #expect(try db.everything() == before)
    }

    @Test func aThrowPartWayRollsBackReadingsAndTheDeliveredThroughTime() throws {
        try db.ingest(.libreLinkUp, [cgm(at(0), 6.0)])
        try db.ingestor.exemptNextDelivery()
        let before = try db.everything()
        try db.refuse("INSERT", on: "reading", when: "NEW.value = 9.9")
        #expect(throws: DatabaseError.self) {
            try db.ingest(.libreLinkUp, [cgm(at(1), 6.1), cgm(at(2), 9.9), cgm(at(3), 6.3)])
        }
        #expect(try db.everything() == before)
        #expect(try db.isExempt())
    }

    // MARK: Log lines (task 19)

    @Test func eachIngestLogsItsSourceAndDurationThenEachCountOnItsOwnLine() throws {
        try db.ingest(.sensor, [cgm(at(0), 6.0)])
        // At 0 again, 0.5 away: refused and disputed. At 1 and 2: stored.
        try db.ingest(.sensor, [cgm(at(0, seconds: 10), 6.5), cgm(at(1), 6.1), cgm(at(2), 6.2)])

        let ingest = db.lines.info("ingest")
        #expect(ingest.count == 2)
        #expect(ingest.allSatisfy { $0.hasPrefix("event=ingest code=sensor ms=") })
        #expect(db.lines.info("ingest_stored") == ["event=ingest_stored code=sensor count=1", "event=ingest_stored code=sensor count=2"])
        #expect(db.lines.info("ingest_refused") == ["event=ingest_refused code=sensor count=0", "event=ingest_refused code=sensor count=1"])
        #expect(db.lines.info("ingest_disputed") == ["event=ingest_disputed code=sensor count=0", "event=ingest_disputed code=sensor count=1"])
        db.lines.expectLogFieldsOnly()
    }

    @Test func anUnrecognisedDeliveryLogsNoIngest() {
        #expect(throws: SourceFailure.unrecognised) { try db.ingest(.libreLinkUp, [cgm(at(0), .nan)]) }

        #expect(db.lines.info("ingest").isEmpty)
        #expect(db.lines.all == ["event=delivery_unrecognised code=libreLinkUp"])
    }

    // MARK: Deletion (7.4)

    @MainActor @Test func deletingAReadingRemovesItsRowAndLowersTheDisputedCount() async throws {
        try db.ingest(.sensor, [cgm(at(0), 6.0), cgm(at(1), 6.0)])
        try db.ingest(.appleHealth, [cgm(at(0, seconds: 5), 9.0), cgm(at(1, seconds: 5), 9.0)])
        try db.ingestor.ingest(Delivery(source: .appleHealth, readings: [IncomingReading(point: bgl(at(2), 5.0), healthSampleID: UUID())]))
        #expect(try db.disputedCount() == 2)
        let stored = try db.readings()
        let suite = "GlucoseIngestorTests-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let deletion = RecordDeletion(
            storage: db.storage, log: db.log, artefacts: ArtefactStore(directory: db.directory),
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite))),
            exportDirectory: db.directory.appending(path: "tmp/export")
        )

        try await deletion.delete(.rows(events: [], readings: [stored[0].seq, stored[2].seq]))

        #expect(try db.disputedCount() == 1)
        let rows = try db.read { try Int64.fetchSet($0, sql: "SELECT reading_seq FROM glucose_reading") }
        #expect(rows == [stored[1].seq])
    }
}
