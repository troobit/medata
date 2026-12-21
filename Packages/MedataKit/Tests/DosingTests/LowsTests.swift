import Foundation
import GRDB
import Records
import Testing
@testable import Dosing

/// Lows with no carbohydrate recorded, and the `noeat` choice (dosing 15.1, 15.2, 15.4). A low here
/// starts at 08:00 on 2027-01-15, and `now` is two hours later unless a test says otherwise.
struct LowsTests {
    private let now = base + 2 * 3600

    /// A reading below the bound, `minutes` after 08:00.
    private func low(_ minutes: Double, seq: Int64 = 1) -> LowReading {
        LowReading(seq: seq, time: base + minutes * 60)
    }

    private func meal(_ grams: Int?, at time: Date, kind: CarbohydrateEvent.Kind = .intake) -> CarbohydrateEvent {
        CarbohydrateEvent(id: id(101), kind: kind, time: LocalInstant(time, utcOffsetMinutes: 0), grams: grams)
    }

    private func find(
        _ readings: [LowReading], _ carbohydrate: [CarbohydrateEvent] = [], dismissals: [Date] = [], now: Date? = nil
    ) -> [UnansweredLow] {
        Lows.find(readings: readings, carbohydrate: carbohydrate, dismissals: dismissals, now: now ?? self.now)
    }

    // MARK: Which readings are one low

    @Test func readingsLessThanAnHourApartAreOneLow() {
        #expect(find([low(0, seq: 4), low(59, seq: 5)]) == [UnansweredLow(firstReading: 4, time: base, lastReading: base + 59 * 60)])

        let two = find([low(0, seq: 4), low(60, seq: 5)])
        #expect(two.map(\.firstReading) == [5, 4], "latest first")
        #expect(two.map(\.time) == [base + 3600, base])
        #expect(two.map(\.lastReading) == [base + 3600, base])
    }

    @Test func theOrderTheReadingsAreGivenInDoesNotMatter() {
        #expect(find([low(20, seq: 2), low(0, seq: 3), low(40, seq: 1)]) == [
            UnansweredLow(firstReading: 3, time: base, lastReading: base + 40 * 60),
        ])
    }

    @Test func withNoReadingThereIsNoLow() {
        #expect(find([]).isEmpty)
    }

    // MARK: Answered (15.1)

    @Test func aMealOrAnIntakeAnswersItFromItsTimeToHalfAnHourAfterItsLastReading() {
        let readings = [low(0), low(20, seq: 2)]
        let (first, last) = (base, base + 50 * 60)
        for time in [first, base + 600, last] {
            #expect(find(readings, [meal(15, at: time)]).isEmpty)
            #expect(find(readings, [meal(60, at: time, kind: .meal)]).isEmpty)
            #expect(find(readings, [meal(nil, at: time, kind: .meal)]).isEmpty, "a meal with no total is still a meal")
            #expect(find(readings, [meal(0, at: time, kind: .meal)]).isEmpty)
        }
        for time in [first - 0.001, last + 0.001] {
            #expect(find(readings, [meal(15, at: time)]).count == 1)
            #expect(find(readings, [meal(60, at: time, kind: .meal)]).count == 1)
        }
    }

    @Test func anIntakeOfNoCarbohydrateDoesNotAnswerIt() {
        #expect(find([low(0)], [meal(0, at: base + 600)]).count == 1)
    }

    @Test func foodAnswersOnlyTheLowItIsFor() {
        #expect(find([low(0, seq: 1), low(65, seq: 2)], [meal(15, at: base + 10 * 60)]).map(\.firstReading) == [2])
    }

    // MARK: Shown (15.2)

    @Test func itIsShownFromHalfAnHourToADayAfterItsTime() {
        for (after, shown) in [(1799.999, false), (1800, true), (86_400, true), (86_400.001, false)] {
            #expect(find([low(0)], now: base + after).count == (shown ? 1 : 0), "\(after)")
        }
    }

    /// The run began too long ago, though it has readings within the day.
    @Test func aLowThatBeganMoreThanADayAgoIsDropped() {
        let readings = (0...5).map { low(Double($0) * 30, seq: Int64($0)) }
        #expect(find(readings, now: base + 86_400 + 600).isEmpty)
    }

    // MARK: Dismissed (15.4)

    @Test func aChoiceTimedWithinTheLowDismissesIt() {
        let readings = [low(0), low(20, seq: 2)]
        for time in [base, base + 600, base + 20 * 60] {
            #expect(find(readings, dismissals: [time]).isEmpty)
        }
        for time in [base - 0.001, base + 20 * 60 + 0.001] {
            #expect(find(readings, dismissals: [time]).count == 1)
        }
    }

    /// Dismissed at its first reading below 3.9, it is found under 4.4 from an earlier one.
    @Test func aDismissedLowStaysDismissedUnderAnotherLowerBound() {
        let under39 = [low(10, seq: 2), low(20, seq: 3)]
        let dismissed = find(under39)[0].time
        #expect(find(under39, dismissals: [dismissed]).isEmpty)
        #expect(find([low(0)] + under39 + [low(30, seq: 4)], dismissals: [dismissed]).isEmpty)
    }

    // MARK: The time the entry opens with (15.3)

    @Test func carbohydrateIsEnteredAtTheLowsTime() {
        #expect(find([low(0), low(20, seq: 2)]).map(\.entryTime) == [base])
    }
}

/// The `noeat` choices as they are stored (15.4).
@MainActor
struct LowDismissalsTests {
    private let database: DosingDatabase
    private let dismissals: LowDismissals

    init() throws {
        database = try DosingDatabase()
        dismissals = LowDismissals(storage: database.storage)
    }

    private func stored() throws -> [Date] {
        try database.read(dismissals.times)
    }

    private func low(_ reading: Reading) -> UnansweredLow {
        UnansweredLow(firstReading: reading.seq, time: reading.time, lastReading: reading.time + 600)
    }

    @Test func aChoiceIsOneRowOnTheFirstReadingAndGoesWithIt() async throws {
        let reading = try database.insertReading(at: base, value: 3.2)
        try database.insertReading(at: base + 600, value: 3.4)

        try await dismissals.dismiss(low(reading))

        #expect(try database.rows("low_dismissal") == ["[reading_seq:\(reading.seq) time:\(base.milliseconds)]"])
        #expect(try stored() == [base])
        #expect(try database.rows("event").isEmpty, "it is no event")

        try await database.delete(.rows(events: [], readings: [reading.seq]))
        #expect(try stored().isEmpty)
    }

    /// The reading was given another time after the choice, so the low came back and was dismissed again.
    @Test func aSecondChoiceOnTheSameReadingTakesTheFirstsPlace() async throws {
        var reading = try database.insertReading(at: base, value: 3.2)
        try await dismissals.dismiss(low(reading))
        reading.time = base + 60
        try database.write { try database.log.update(reading, in: $0) }

        try await dismissals.dismiss(low(reading))

        #expect(try stored() == [base + 60])
    }

    /// The reading went as the line was tapped. The line goes with it.
    @Test func aChoiceOnADeletedReadingStoresNothing() async throws {
        let reading = try database.insertReading(at: base, value: 3.2)
        try await database.delete(.rows(events: [], readings: [reading.seq]))

        try await dismissals.dismiss(low(reading))

        #expect(try stored().isEmpty)
    }
}
