import Foundation
import GRDB
import MedataKit
import Platform
import Records
import Testing
@testable import Dosing

/// `Lows.find` and the `noeat` store (dosing 15.1, 15.2, 15.4). Times are minutes from `start`,
/// which is where each test's first low begins; `now` is two hours later unless a test says.
struct LowsTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func at(_ minutes: Double, milliseconds: Double = 0) -> Date {
        start + minutes * 60 + milliseconds / 1000
    }

    private func readings(_ minutes: Double...) -> [LowReading] {
        minutes.enumerated().map { LowReading(seq: Int64($0.offset + 1), time: Self.at($0.element)) }
    }

    private func food(_ kind: CarbohydrateEvent.Kind, _ minutes: Double, milliseconds: Double = 0, grams: Int? = 15) -> CarbohydrateEvent {
        CarbohydrateEvent(id: UUID(), kind: kind, time: LocalInstant(Self.at(minutes, milliseconds: milliseconds), utcOffsetMinutes: 0), grams: grams)
    }

    private func find(
        _ readings: [LowReading], food: [CarbohydrateEvent] = [], dismissals: [Date] = [], now: Double = 120
    ) -> [UnansweredLow] {
        Lows.find(readings: readings, carbohydrate: food, dismissals: dismissals, now: Self.at(now))
    }

    // MARK: Grouping

    @Test func readings59MinutesApartAreOneLowAnd60MinutesApartAreTwo() {
        let one = find(readings(0, 59), now: 120)
        #expect(one.count == 1)
        #expect(one.first?.time == Self.at(0))
        #expect(one.first?.lastReading == Self.at(59))

        let two = find(readings(0, 60), now: 120)
        #expect(two.map(\.time) == [Self.at(60), Self.at(0)], "latest first")
        #expect(two.map(\.lastReading) == [Self.at(60), Self.at(0)])
    }

    @Test func theLowsTimeIsItsFirstReadingsWhateverOrderTheReadingsComeIn() {
        // The readings are the `cgm` and `bgl` ones together; `find` is given no provenance.
        let low = find(readings(20, 0, 10).shuffled()).first
        #expect(low?.time == Self.at(0))
        #expect(low?.firstReading == 2, "the `seq` of the reading at the low's time")
        #expect(low?.lastReading == Self.at(20))
    }

    @Test func entryTimeIsTheLowsTime() {
        #expect(find(readings(0, 10, 20)).first?.entryTime == Self.at(0))
    }

    // MARK: Answered (15.1)

    @Test func aMealAndAnIntakeAbove0gAnswerItAndAnIntakeOf0gDoesNot() {
        let low = readings(0, 10)
        #expect(find(low, food: [food(.meal, 5)]).isEmpty)
        #expect(find(low, food: [food(.meal, 5, grams: nil)]).isEmpty, "a meal answers whatever its total")
        #expect(find(low, food: [food(.intake, 5, grams: 1)]).isEmpty)
        #expect(find(low, food: [food(.intake, 5, grams: 0)]).count == 1)
        #expect(find(low, food: [food(.intake, 5, grams: nil)]).count == 1)
    }

    @Test func foodAnswersFromTheLowsTimeTo30MinutesAfterItsLastReadingAndNotAMillisecondOutside() {
        let low = readings(0, 10)
        #expect(find(low, food: [food(.intake, 0)]).isEmpty, "at the low's time")
        #expect(find(low, food: [food(.intake, 40)]).isEmpty, "30 minutes after the last reading")
        #expect(find(low, food: [food(.intake, 0, milliseconds: -1)]).count == 1)
        #expect(find(low, food: [food(.intake, 40, milliseconds: 1)]).count == 1)
    }

    // MARK: Shown (15.2)

    @Test func aLowIsShownFrom30MinutesTo24HoursAfterItsTimeBothEndsIncluded() {
        let low = readings(0)
        #expect(Lows.find(readings: low, carbohydrate: [], dismissals: [], now: Self.at(30, milliseconds: -1)).isEmpty)
        #expect(find(low, now: 30).count == 1)
        #expect(find(low, now: 24 * 60).count == 1)
        #expect(Lows.find(readings: low, carbohydrate: [], dismissals: [], now: Self.at(24 * 60, milliseconds: 1)).isEmpty)
    }

    @Test func aLowThatBeganMoreThan24HoursBeforeNowIsDroppedAlthoughItsReadingsGoOn() {
        // A run that began before the loaded period: its first loaded reading is over 24 hours old.
        let run = (0...30).map { LowReading(seq: Int64($0 + 1), time: Self.at(Double($0) * 50)) }
        #expect(find(run, now: 25 * 60).isEmpty)
    }

    @Test func severalLowsAreListedLatestFirst() {
        let lows = find(readings(0, 100, 200), now: 300)
        #expect(lows.map(\.time) == [Self.at(200), Self.at(100), Self.at(0)])
    }

    // MARK: Dismissed (15.4)

    @Test func aDismissalFromTheLowsTimeToItsLastReadingDismissesIt() {
        let low = readings(0, 10, 20)
        #expect(find(low, dismissals: [Self.at(0)]).isEmpty)
        #expect(find(low, dismissals: [Self.at(20)]).isEmpty)
        #expect(find(low, dismissals: [Self.at(0) - 0.001]).count == 1)
        #expect(find(low, dismissals: [Self.at(20) + 0.001]).count == 1)
    }

    @Test func aDismissalHoldsWhenTheSameReadingsAreGroupedUnderAnotherLowerBound() {
        // Under the bound the choice was made at, the low began at minute 10. Under a higher
        // bound the readings at 0 and 30 are below it too: one longer low, still dismissed.
        let dismissal = Self.at(10)
        #expect(find(readings(10, 20), dismissals: [dismissal]).isEmpty)
        #expect(find(readings(0, 10, 20, 30), dismissals: [dismissal]).isEmpty)
        // Under a lower bound only the reading at 20 is below it: the choice is before that low.
        #expect(find(readings(20), dismissals: [dismissal]).count == 1)
    }

    // MARK: The `noeat` store

    @Test @MainActor func theStoreInsertsOneRowKeyedByTheFirstReadingAndDeletingThatReadingRemovesIt() async throws {
        let fixture = try ScheduleFixture()
        let stored = try await fixture.storage.database.write { db in
            try fixture.log.insert(
                [0, 10].map { ReadingDraft(time: Self.at($0), value: 3.1, kind: "cgm", mark: "sensor") }, in: db
            )
        }
        let low = try #require(find(stored.map { LowReading(seq: $0.seq, time: $0.time) }).first)
        let store = NoEatStore(storage: fixture.storage)

        try await store.dismiss(low)
        // A second press of the control writes no second row.
        try await store.dismiss(low)

        let rows = try await fixture.storage.database.read { try Int64.fetchAll($0, sql: "SELECT reading_seq FROM low_dismissal") }
        #expect(rows == [stored[0].seq])
        let times = try await fixture.storage.database.read { try NoEatStore.times(from: Self.at(-60), in: $0) }
        #expect(times == [stored[0].time], "the first reading's time, as the reading holds it")
        #expect(try await fixture.storage.database.read { try NoEatStore.times(from: Self.at(1), in: $0) }.isEmpty)
        #expect(find(stored.map { LowReading(seq: $0.seq, time: $0.time) }, dismissals: times).isEmpty)

        try await fixture.deletion.delete(.rows(events: [], readings: [stored[0].seq]))

        #expect(try await fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM low_dismissal") } == 0)
    }
}
