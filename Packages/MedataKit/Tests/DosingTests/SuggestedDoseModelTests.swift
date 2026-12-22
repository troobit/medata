import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import Dosing

/// The model behind every dose pill (dosing 1.6, 1.7, 6.2, 6.5, 6.6).
@MainActor
final class SuggestedDoseModelTests {
    private let suite = "SuggestedDoseModelTests-\(UUID())"
    private let settings: InsulinSettingsStore
    private let database: DosingDatabase
    private let glucose = StubGlucose()
    /// 20 seconds into a minute.
    private let clock = TestClock(at(13).instant + 20)
    private let lines = Lines()

    /// The lines logged.
    private final class Lines: Sendable {
        private let logged = Mutex<[String]>([])
        var all: [String] { logged.withLock { $0 } }
        func add(_ line: String) { logged.withLock { $0.append(line) } }
    }

    init() throws {
        settings = InsulinSettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        database = try DosingDatabase(zone: .gmt)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The closures capture the objects they read, never the test: the database observation holds
    /// them, and the last of them can go on the database's own queue, where closing it would wait for itself.
    private func model(_ reference: SuggestedDoseModel.Reference, grams: Int?, at time: LocalInstant = at(13)) -> SuggestedDoseModel {
        let model = SuggestedDoseModel(
            database: database.storage.database,
            loader: DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings), reference: reference,
            now: { [clock] in clock.now }, zone: { [clock] in clock.zone }, sleep: { [clock] in try await clock.sleep($0) },
            log: Log(category: "dosing") { [lines] _, line in lines.add(line) }
        )
        model.subject = Subject(id: nil, time: time, grams: grams)
        return model
    }

    /// Runs `body` while the model follows its records, as it does while its page shows.
    private func whileObserving(_ model: SuggestedDoseModel, _ body: () async throws -> Void) async throws {
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        try await body()
    }

    // MARK: What reaches the dose (1.7, 6.6)

    @Test func aWrittenAndADeletedEventReachTheDose() async throws {
        let model = model(.present, grams: 60)
        #expect(model.working == nil, "nothing is read before it is observed")

        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 6 }

            let dose = try database.insert(.insulin, at: at(13).instant, value: 4, kind: "bolus")
            try await eventually { model.working?.suggested == 2 }
            #expect(model.working?.remaining.items.map(\.id) == [dose.id])

            try await database.delete(.rows(events: [dose.seq], readings: []))
            try await eventually { model.working?.suggested == 6 }
        }
    }

    @Test func aNewReadingReachesTheDose() async throws {
        try settings.set(\.target, to: Tenths(raw: 60))
        try settings.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        // Read through the database it is given, as glucose's own rule does, so it is followed.
        let sources = DoseSources { [log = database.log] db, instant in
            try log.latestReading(kind: nil, before: instant, in: db).map {
                GlucoseReading(seq: $0.seq, value: tenths($0.value), time: $0.time, provenance: .cgm)
            }
        }
        let model = SuggestedDoseModel(
            database: database.storage.database, loader: DoseContextLoader(log: database.log, sources: sources, settings: settings),
            reference: .at(at(13))
        )
        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 0 }

            try database.insertReading(at: at(12, 55).instant, value: 10)

            try await eventually { model.working?.suggested == 2 }
        }
    }

    @Test func aChangedSettingReachesTheDose() async throws {
        let model = model(.at(at(13)), grams: 60)
        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 6 }

            try settings.set(\.ratios[.lunch], to: Tenths(raw: 200))

            try await eventually { model.working?.suggested == 3 }
        }
    }

    @Test func settingTheSubjectRecalculatesAtOnceWithNoRead() async throws {
        let model = model(.at(at(13)), grams: 60)
        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 6 }
            let reads = glucose.asked.count

            model.subject?.grams = 30

            #expect(model.working?.suggested == 3)
            try await settle()
            #expect(glucose.asked.count == reads)
        }
    }

    @Test func workingOutADoseWritesNothing() async throws {
        try database.insert(.intake, at: at(12).instant, value: 40)
        func changes() throws -> Int { try database.write { $0.totalChangesCount } }
        let before = try changes()

        let model = model(.present, grams: 60)
        try await whileObserving(model) {
            try await eventually { model.working != nil }
            model.subject?.grams = 30
        }

        #expect(try changes() == before)
    }

    // MARK: The reference instant (2.2)

    @Test func thePresentIsTheClockAndTheDevicesOffset() async throws {
        clock.zone = try #require(TimeZone(secondsFromGMT: 2 * 3600))
        let model = model(.present, grams: 60, at: at(9))
        try await whileObserving(model) {
            try await eventually { model.working != nil }

            #expect(model.working?.reference == LocalInstant(clock.now, utcOffsetMinutes: 120))
            #expect(model.working?.coverage?.band == .breakfast, "the subject keeps the time its form shows")
        }
    }

    @Test func thePresentMovesOnAtEachMinute() async throws {
        try database.insert(.insulin, at: at(13).instant, value: 10, kind: "bolus")
        let model = model(.present, grams: 100)
        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 0 && !clock.sleeps.isEmpty }
            #expect(clock.sleeps == [.seconds(40)], "to the start of the next minute")

            clock.pass(to: at(14, 15).instant)

            // 10 U × 0.694 is left after 75 minutes.
            try await eventually { model.working?.suggested == 3 }
            #expect(model.working?.reference == at(14, 15))
            try await eventually { clock.sleeps.count == 2 }
            #expect(clock.sleeps.last == .seconds(60))
        }
    }

    @Test func aRecordsOwnTimeIsTheReferenceWithTheOffsetGiven() async throws {
        let reference = at(13, offset: 330)
        let model = model(.at(reference), grams: 60, at: reference)
        try await whileObserving(model) {
            try await eventually { model.working != nil }

            #expect(model.working?.reference == reference)
            #expect(glucose.asked == [reference.instant])
            #expect(clock.sleeps.isEmpty, "it does not follow the clock")
        }
    }

    // MARK: Given (6.5)

    @Test func givenSumsTheBolusesWithin45MinutesEitherSide() async throws {
        let model = model(.at(at(13)), grams: 60)
        try await whileObserving(model) {
            try await eventually { model.working != nil }
            #expect(model.given == nil)

            for (minute, units) in [(-46, 20.0), (46, 10)] {
                try database.insert(.insulin, at: at(13, minute).instant, value: units, kind: "bolus")
            }
            try await eventually { model.working?.remaining.items.count == 1 }
            #expect(model.given == nil, "46 minutes is too far")

            for (minute, units) in [(-45, 3.0), (45, 1)] {
                try database.insert(.insulin, at: at(13, minute).instant, value: units, kind: "bolus")
            }
            try await eventually { model.given == 4 }
        }
    }

    // MARK: No dose (6.2)

    @Test func aSubjectWithNoTotalHasNoDose() async throws {
        let model = model(.at(at(13)), grams: nil)
        try await whileObserving(model) {
            try await eventually { !self.glucose.asked.isEmpty }
            try await settle()
            #expect(model.working == nil)

            model.subject?.grams = 60
            #expect(model.working?.suggested == 6)

            model.subject?.grams = nil
            #expect(model.working == nil)
        }
    }

    /// One line for each read, with how long it and the calculation took and nothing of either.
    @Test func eachReadIsTimedInTheLog() async throws {
        let model = model(.present, grams: 60)
        try await whileObserving(model) {
            try await eventually { lines.all.count == 1 }
            model.subject?.grams = 40
            #expect(model.working?.suggested == 4)
            #expect(lines.all.count == 1, "a calculation alone reads nothing")

            try database.insert(.insulin, at: at(13).instant, value: 4, kind: "bolus")
            try await eventually { lines.all.count == 2 }
            #expect(model.working?.suggested == 0)
        }
        for line in lines.all {
            #expect(line.wholeMatch(of: /event=dose_read ms=\d+/) != nil, "\(line)")
        }
    }

    @Test func aReadThatThrowsHasNoDoseAndIsLogged() async throws {
        let model = model(.present, grams: 60)
        try await whileObserving(model) {
            try await eventually { model.working?.suggested == 6 }
            glucose.fails = true

            try database.insert(.insulin, at: at(13).instant, value: 4, kind: "bolus")

            try await eventually { model.working == nil }
            #expect(lines.all.filter { $0.hasPrefix("event=dose_read_failed code=") }.count == 1)

            // The next minute reads again.
            glucose.fails = false
            clock.pass(to: at(13, 1).instant)
            try await eventually { model.working?.suggested == 2 }
        }
    }
}
