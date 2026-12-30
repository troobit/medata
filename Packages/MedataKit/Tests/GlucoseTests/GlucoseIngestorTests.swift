import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Testing
import WidgetShared
@testable import Glucose

/// Ingestion: deduplication and the deleted-reading rule (glucose 1.1–1.4, 2.1–2.5, 3.3, 7.1, 7.2, 7.4).
struct GlucoseIngestorTests {
    private let database: GlucoseDatabase

    init() throws {
        database = try GlucoseDatabase()
    }

    // MARK: Storing (1.1, 1.2)

    @Test(arguments: [SourceID.appleHealth, .libreLinkUp, .sensor])
    func theFirstReadingForAMinuteIsStoredWithItsKindValueTimeAndSource(source: SourceID) throws {
        let result = try database.ingest(source, [cgm(6.2, at: base + 12)])
        #expect(result == IngestResult(stored: 1, refused: 0, disputed: 0))
        let stored = try #require(try database.readings().first)
        #expect(stored.kind == "cgm")
        #expect(stored.value == 6.2)
        #expect(stored.time == base + 12)
        #expect(stored.mark == source.rawValue)
        // A row of glucose's own table is kept only for a disputed reading or an Apple Health `bgl` one.
        #expect(try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM glucose_reading") } == 0)
    }

    @Test func everyReadingForAMinuteThatHoldsNoneIsStored() throws {
        let readings = (0..<180).map { cgm(5.0 + Double($0 % 30) / 10, at: base + minutes(Double($0))) }
        #expect(try database.ingest(.sensor, readings) == IngestResult(stored: 180, refused: 0, disputed: 0))
        #expect(try database.readings().count == 180)
    }

    // MARK: Deduplication (2.1, 2.2)

    @Test(arguments: [SourceID.appleHealth, .libreLinkUp, .sensor])
    func aSecondReadingForTheMinuteIsRefusedWhicheverSourceSentIt(second: SourceID) throws {
        try database.ingest(.appleHealth, [cgm(6.2, at: base + 5)])
        let first = try database.readings()
        try database.exemptNextDelivery()
        let result = try database.ingest(second, [cgm(6.3, at: base + 20)])
        #expect(result == IngestResult(stored: 0, refused: 1, disputed: 0))
        // Value, time, provenance and source are the first's.
        #expect(try database.readings() == first)
    }

    @Test func theMinuteIsTheNearestAndAReadingExactlyBetweenBelongsToTheLater() throws {
        try database.ingest(.appleHealth, [cgm(6.0, at: base)])
        // 29.999 s after is the same minute; 30 s after is the next; 30.001 s before is the one before.
        #expect(try database.ingest(.appleHealth, [cgm(6.0, at: base + 29.999)]).refused == 1)
        #expect(try database.ingest(.appleHealth, [cgm(6.0, at: base - 30)]).refused == 1)
        #expect(try database.ingest(.appleHealth, [cgm(6.0, at: base + 30)]).stored == 1)
        #expect(try database.ingest(.appleHealth, [cgm(6.0, at: base - 30.001)]).stored == 1)
        #expect(try database.readings().count == 3)
    }

    @Test func aSecondReadingForOneMinuteInsideADeliveryMeetsTheFirstAsAStoredOne() throws {
        // Handed over newest first: the earlier of the two is the one stored.
        let result = try database.ingest(.sensor, [cgm(7.0, at: base + 20), cgm(6.2, at: base + 5), cgm(6.4, at: base + 60)])
        #expect(result == IngestResult(stored: 2, refused: 1, disputed: 1))
        let stored = try database.readings()
        #expect(stored.map(\.value) == [6.2, 6.4])
        #expect(try database.disputed() == [stored[0].seq])
    }

    // MARK: Disputed (2.3)

    @Test(arguments: [(6.5, false), (5.9, false), (6.6, true), (5.8, true), (6.2, false)])
    func aRefusedReadingMoreThanThreeTenthsAwayMarksTheStoredOneDisputed(value: Double, disputes: Bool) throws {
        try database.ingest(.appleHealth, [cgm(6.2, at: base)])
        let result = try database.ingest(.appleHealth, [cgm(value, at: base + 10)])
        #expect(result == IngestResult(stored: 0, refused: 1, disputed: disputes ? 1 : 0))
        #expect(try database.disputedCount() == (disputes ? 1 : 0))
        #expect(try database.readings().map(\.value) == [6.2])
    }

    /// 0.1 + 0.2 is not 0.3 as a `Double`; in whole tenths it is.
    @Test func valuesCompareInWholeTenths() throws {
        try database.ingest(.appleHealth, [cgm(0.1 + 0.2, at: base)])
        #expect(try database.ingest(.appleHealth, [cgm(0.6, at: base + 10)]).disputed == 0)
        #expect(try database.ingest(.appleHealth, [cgm(0.7, at: base + 10)]).disputed == 1)
    }

    @Test func aReadingIsMarkedDisputedOnce() throws {
        try database.ingest(.appleHealth, [cgm(6.2, at: base)])
        #expect(try database.ingest(.appleHealth, [cgm(7.0, at: base + 10)]).disputed == 1)
        #expect(try database.ingest(.appleHealth, [cgm(7.5, at: base + 20)]).disputed == 0)
        #expect(try database.disputedCount() == 1)
    }

    // MARK: bgl (2.4, 2.5)

    @Test func bglIsNeverMatchedAgainstCgm() throws {
        try database.ingest(.sensor, [cgm(6.2, at: base)])
        #expect(try database.ingest(.appleHealth, [bgl(9.0, at: base, sample: UUID())]).stored == 1)
        #expect(try database.ingest(.sensor, [cgm(6.3, at: base + minutes(1)), cgm(6.4, at: base + minutes(2))]).stored == 2)
        // A `cgm` reading for the minute of a stored `bgl` one is stored too.
        try database.ingest(.appleHealth, [bgl(8.0, at: base + minutes(10), sample: UUID())])
        #expect(try database.ingest(.sensor, [cgm(6.5, at: base + minutes(10))]).stored == 1)
        #expect(try database.disputedCount() == 0)
        #expect(try database.readings().map(\.kind) == ["cgm", "bgl", "cgm", "cgm", "bgl", "cgm"])
    }

    @Test func bglReadingsOfOneMinuteAreAllStoredAtTheirOwnTimes() throws {
        let result = try database.ingest(.appleHealth, [bgl(7.0, at: base + 1, sample: UUID()), bgl(7.4, at: base + 9, sample: UUID())])
        #expect(result.stored == 2)
        #expect(try database.readings().map(\.time) == [base + 1, base + 9])
    }

    @Test func anAppleHealthBglReadingIsStoredOncePerSample() throws {
        let sample = UUID()
        #expect(try database.ingest(.appleHealth, [bgl(7.0, at: base, sample: sample)]).stored == 1)
        #expect(try database.ingest(.appleHealth, [bgl(7.0, at: base, sample: sample)]) == IngestResult(stored: 0, refused: 1, disputed: 0))
        // Another sample at the same time with the same value is another reading.
        #expect(try database.ingest(.appleHealth, [bgl(7.0, at: base, sample: UUID())]).stored == 1)
        let stored = try database.readings()
        #expect(stored.count == 2)
        #expect(stored.allSatisfy { $0.mark == "appleHealth" && $0.kind == "bgl" })
        let held = try database.read { try String.fetchAll($0, sql: "SELECT health_sample_id FROM glucose_reading ORDER BY reading_seq") }
        #expect(held.first == sample.uuidString)
        #expect(held.count == 2)
    }

    // MARK: Deleted readings (7.1, 7.2)

    /// The phone was out of the sensor's reach: the readings of that time come after a later one (7.1).
    @Test(arguments: [SourceID.libreLinkUp, .sensor], [SourceID.libreLinkUp, .sensor])
    func readingsThatArriveLateAreStored(first: SourceID, second: SourceID) throws {
        try database.ingest(first, [cgm(6.0, at: base), cgm(7.0, at: base + minutes(20))])
        let late = [cgm(6.2, at: base + minutes(5)), cgm(6.5, at: base + minutes(10)), cgm(6.8, at: base + minutes(15))]
        #expect(try database.ingest(second, late) == IngestResult(stored: 3, refused: 0, disputed: 0))
        #expect(try database.readings().sorted { $0.time < $1.time }.map(\.value) == [6.0, 6.2, 6.5, 6.8, 7.0])
        #expect(try database.state().cgmDeletedThrough == nil)
    }

    @Test func aDeletionRefusesWhatIsTimedAtOrBeforeItAndNothingLater() throws {
        try database.ingest(.libreLinkUp, [cgm(6.0, at: base), cgm(6.1, at: base + minutes(5)), cgm(6.4, at: base + minutes(20))])
        try database.delete([try database.readings()[1].seq])
        #expect(try database.state().cgmDeletedThrough == 1_800_000_300_000)
        // Dropped readings are not compared, so the stored one is not disputed.
        let result = try database.ingest(.libreLinkUp, [cgm(9.0, at: base), cgm(6.1, at: base + minutes(5)), cgm(6.2, at: base + minutes(10))])
        #expect(result == IngestResult(stored: 1, refused: 0, disputed: 0))
        // A deletion of an earlier reading does not move the time back.
        try database.delete([try database.readings()[0].seq])
        #expect(try database.state().cgmDeletedThrough == 1_800_000_300_000)
    }

    @Test func deletingAMeterReadingRefusesNothing() throws {
        try database.ingest(.appleHealth, [bgl(6.0, at: base + minutes(5), sample: UUID())])
        try database.delete([try database.readings()[0].seq])
        #expect(try database.state().cgmDeletedThrough == nil)
    }

    @Test func aDeletedReadingIsNotStoredAgain() throws {
        let history = (0..<10).map { cgm(6.0, at: base + minutes(Double($0))) }
        try database.ingest(.libreLinkUp, history)
        let gone = try database.readings()[4]
        try database.delete([gone.seq])
        // The next fetch returns the same history, five of it later than the deletion, and one more reading.
        let result = try database.ingest(.libreLinkUp, history + [cgm(6.3, at: base + minutes(10))])
        #expect(result == IngestResult(stored: 1, refused: 5, disputed: 0))
        #expect(try !database.readings().contains { $0.time == gone.time })
    }

    @Test func anExemptDeliveryStoresOlderReadingsAndClearsTheExemption() throws {
        try database.ingest(.sensor, [cgm(6.0, at: base), cgm(6.1, at: base + minutes(5))])
        try database.delete([try database.readings()[1].seq])
        try database.exemptNextDelivery()
        #expect(try database.state().exemptNextDelivery)
        // Older than the deletion, and compared with what is stored.
        let result = try database.ingest(.libreLinkUp, [cgm(5.5, at: base - minutes(30)), cgm(7.0, at: base + 10)])
        #expect(result == IngestResult(stored: 1, refused: 1, disputed: 1))
        #expect(try !database.state().exemptNextDelivery)
        #expect(try database.state().cgmDeletedThrough == 1_800_000_300_000)
        #expect(try database.ingest(.libreLinkUp, [cgm(5.4, at: base - minutes(40))]).stored == 0)
    }

    @Test func appleHealthIsNotHeldToADeletion() throws {
        try database.ingest(.sensor, [cgm(6.0, at: base)])
        try database.delete([try database.readings()[0].seq])
        #expect(try database.ingest(.appleHealth, [cgm(5.0, at: base - minutes(30))]).stored == 1)
    }

    /// What a widget fetched and the app does not hold: later than a deletion, in a free minute.
    @Test func missingLeavesOutHeldMinutesAndWhatADeletionRefuses() throws {
        try database.ingest(.libreLinkUp, [cgm(6.0, at: base), cgm(6.1, at: base + minutes(5)), cgm(6.2, at: base + minutes(20))])
        try database.delete([try database.readings()[1].seq])
        let points = [-5.0, 0, 5, 10, 20].map { cgm(6.5, at: base + minutes($0)).point }
        #expect(try database.ingestor.missing(from: points) == [points[3]])
    }

    @Test func anEmptyDeliveryChangesNothing() throws {
        try database.exemptNextDelivery()
        #expect(try database.ingest(.libreLinkUp, []) == IngestResult(stored: 0, refused: 0, disputed: 0))
        // The exemption is for the first delivery that carries readings.
        #expect(try database.state() == GlucoseState(cgmDeletedThrough: nil, exemptNextDelivery: true, healthAnchor: nil))
    }

    // MARK: What is logged (task 19)

    @Test func eachDeliveryStoredIsOneLineWithItsSourceAndItsCounts() throws {
        try database.ingest(.appleHealth, [cgm(6.0, at: base), cgm(6.2, at: base + minutes(1))])
        try database.ingest(.appleHealth, [cgm(7.0, at: base + 5), cgm(6.3, at: base + minutes(1) + 5)])

        let lines = database.lines.info("ingest").map { $0.replacing(/\ ms=[0-9]+$/, with: "") }
        #expect(lines == ["event=ingest code=appleHealth count=2 count=0 count=0", "event=ingest code=appleHealth count=0 count=2 count=1"])
        database.lines.expectFieldsOnly()
    }

    @Test func aDeliveryThatIsNotStoredIsNotLogged() throws {
        #expect(throws: IngestError.unrecognised) { try database.ingest(.sensor, [cgm(.nan, at: base)]) }

        #expect(database.lines.info("ingest").isEmpty)
    }

    // MARK: Apple Health's anchor and writers (4.2, 4.5)

    @Test func theAnchorAndTheWritersAreStoredWithTheReadings() throws {
        let meter = HealthWriter(bundleID: "com.example.meter", name: "Meter", provenance: .cgm)
        try database.ingest(.appleHealth, [cgm(6.0, at: base)], anchor: Data([1, 2, 3]), writers: [meter])
        #expect(try database.state().healthAnchor == Data([1, 2, 3]))
        #expect(try writers() == ["com.example.meter|Meter|cgm"])
    }

    @Test func aWriterAlreadyListedKeepsTheProvenanceTheUserSet() throws {
        try database.ingest(.appleHealth, [], writers: [HealthWriter(bundleID: "com.example.meter", name: "Meter", provenance: .cgm)])
        try database.write { try $0.execute(sql: "UPDATE glucose_health_writer SET provenance = 'bgl'") }
        try database.ingest(.appleHealth, [], writers: [HealthWriter(bundleID: "com.example.meter", name: "Meter 2", provenance: .cgm)])
        #expect(try writers() == ["com.example.meter|Meter 2|bgl"])
    }

    @Test func onlyAppleHealthStoresAnAnchor() throws {
        try database.ingest(.sensor, [cgm(6.0, at: base)], anchor: Data([9]), writers: [HealthWriter(bundleID: "a", name: "A", provenance: .cgm)])
        #expect(try database.state().healthAnchor == nil)
        #expect(try writers().isEmpty)
    }

    private func writers() throws -> [String] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM glucose_health_writer ORDER BY bundle_id").map { row in
                "\(row["bundle_id"] as String)|\(row["name"] as String)|\(row["provenance"] as String)"
            }
        }
    }

    // MARK: Validation and rollback (3.3)

    @Test(arguments: [Double.nan, .infinity, -.infinity, 0, -0.1])
    func oneReadingWithAValueThatIsNotAReadingThrowsAndStoresNothing(value: Double) throws {
        #expect(throws: IngestError.unrecognised) {
            try database.ingest(.appleHealth, [cgm(6.0, at: base), cgm(value, at: base + minutes(1))], anchor: Data([1]))
        }
        #expect(try database.readings().isEmpty)
        #expect(try database.state().healthAnchor == nil)
    }

    @Test func aReadingWithNoValidTimeThrows() throws {
        #expect(throws: IngestError.unrecognised) {
            try database.ingest(.sensor, [cgm(6.0, at: Date(timeIntervalSince1970: .nan))])
        }
        #expect(throws: IngestError.unrecognised) {
            try database.ingest(.sensor, [cgm(6.0, at: Date(timeIntervalSince1970: .infinity))])
        }
        #expect(try database.readings().isEmpty)
    }

    /// A throw part-way: the write of the writers, or of the exemption, fails after the readings
    /// and the mark have been written.
    @Test func aThrowPartWayRollsEverythingBackTogether() throws {
        try database.ingest(.appleHealth, [cgm(6.0, at: base)], anchor: Data([1]))
        let before = try database.readings()
        try database.storage.database.writeWithoutTransaction { db in
            try db.execute(sql: """
                CREATE TEMP TRIGGER refuse_writers BEFORE INSERT ON glucose_health_writer
                BEGIN SELECT RAISE(ABORT, 'refused'); END;
                CREATE TEMP TRIGGER refuse_state BEFORE UPDATE OF exempt_next_delivery ON glucose_state
                WHEN new.exempt_next_delivery = 0
                BEGIN SELECT RAISE(ABORT, 'refused'); END
                """)
        }
        #expect(throws: DatabaseError.self) {
            try database.ingest(
                .appleHealth, [cgm(9.0, at: base + 5), cgm(6.1, at: base + minutes(1))], anchor: Data([2]),
                writers: [HealthWriter(bundleID: "a", name: "A", provenance: .cgm)]
            )
        }
        #expect(try database.readings() == before)
        #expect(try database.disputedCount() == 0)
        #expect(try database.state().healthAnchor == Data([1]))

        // For a background source: the readings are written, then clearing the exemption fails.
        try database.exemptNextDelivery()
        #expect(throws: DatabaseError.self) { try database.ingest(.sensor, [cgm(6.3, at: base + minutes(3))]) }
        #expect(try database.readings() == before)
        #expect(try database.state().exemptNextDelivery)
    }

    // MARK: Deletion (7.4)

    @MainActor
    @Test func deletingAReadingRemovesItsRowAndLowersTheDisputedCount() async throws {
        let suite = "GlucoseTests-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let deletion = RecordDeletion(
            storage: database.storage, log: database.log, artefacts: ArtefactStore(directory: database.directory),
            developerMode: DeveloperMode(defaults: try #require(UserDefaults(suiteName: suite))),
            exportDirectory: database.directory.appending(path: "export")
        )
        try database.ingest(.appleHealth, [cgm(6.0, at: base), cgm(6.0, at: base + minutes(1)), bgl(7.0, at: base + minutes(2), sample: UUID())])
        try database.ingest(.appleHealth, [cgm(7.0, at: base + 5), cgm(7.0, at: base + minutes(1) + 5)])
        #expect(try database.disputedCount() == 2)
        let stored = try database.readings()

        try await deletion.delete(.rows(events: [], readings: [stored[0].seq]))
        #expect(try database.disputedCount() == 1)
        #expect(try database.disputed() == [stored[1].seq])

        try await deletion.delete(.rows(events: [], readings: [stored[1].seq, stored[2].seq]))
        #expect(try database.disputedCount() == 0)
        // Nothing of a deleted reading is kept: not its mark, not its sample.
        #expect(try database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM glucose_reading") } == 0)
        #expect(try database.readings().isEmpty)
    }
}
