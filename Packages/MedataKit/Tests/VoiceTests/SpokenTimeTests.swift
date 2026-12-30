import Foundation
import Testing
import Voice

/// A time as it is said (voice 4.3). The instant read is the time of a dose, so each form is held to its minute.
@Suite struct SpokenTimeTests {
    private func parse(_ words: String) -> Date? {
        SpokenTime.parse(words, now: Clock.now, zone: Clock.zone)
    }

    @Test(arguments: ["now", "just now", "Now"])
    func nowIsTheClock(_ words: String) {
        #expect(parse(words) == Clock.now)
    }

    @Test(arguments: [
        ("twenty minutes ago", 20.0), ("20 min ago", 20), ("20 minutes ago", 20), ("a minute ago", 1),
        ("an hour ago", 60), ("half an hour ago", 30), ("2 hours ago", 120), ("two hours ago", 120),
        ("one and a half hours ago", 90), ("twenty five minutes ago", 25), ("Twenty-five minutes ago", 25),
    ])
    func readsHowLongAgo(_ words: String, minutes: Double) {
        #expect(parse(words) == Clock.ago(minutes: minutes))
    }

    @Test(arguments: [
        ("at 14:05", 14, 5), ("14:05", 14, 5), ("at 07:30", 7, 30), ("at 2 pm", 14, 0), ("at 2pm", 14, 0),
        ("at 2:15 p.m.", 14, 15), ("at 9 am", 9, 0), ("at 12 am", 0, 0), ("at 12 pm", 12, 0), ("2 pm", 14, 0),
    ])
    func readsAClockTimeAsTodays(_ words: String, hour: Int, minute: Int) {
        #expect(parse(words) == Clock.today(hour, minute))
    }

    /// An hour said without morning or afternoon is the last time the clock showed it.
    @Test(arguments: [
        ("at half one", 13, 30), ("at half past one", 13, 30), ("at 2", 14, 0), ("at 2:15", 14, 15),
        ("at 3", 3, 0), ("at half eleven", 11, 30), ("at 12:15", 12, 15),
    ])
    func anHourOfEitherHalfOfTheDayIsTheLatestNotLaterThanNow(_ words: String, hour: Int, minute: Int) {
        #expect(parse(words) == Clock.today(hour, minute))
    }

    @Test func anHourOfEitherHalfThatHasNotComeYetIsLater() throws {
        // Ten past midnight: neither 01:30 nor 13:30 has come.
        let early = Clock.today(0, 10)
        let read = try #require(SpokenTime.parse("at half one", now: early, zone: Clock.zone))
        #expect(read == Clock.today(1, 30))
        #expect(read > early)
    }

    /// The resolver refuses a time later than now, so it must come back as later and not as nil or as yesterday's.
    @Test(arguments: [("at 23:15", 23, 15), ("at 3 pm", 15, 0), ("at 14:31", 14, 31)])
    func aClockTimeLaterThanNowComesBackLater(_ words: String, hour: Int, minute: Int) throws {
        let read = try #require(parse(words))
        #expect(read == Clock.today(hour, minute))
        #expect(read > Clock.now)
    }

    @Test func readsAnISODateAndTime() {
        let instant = Clock.today(14, 5)
        #expect(parse("2026-12-31T14:05:00Z") == instant)
        #expect(parse("2026-12-31T15:05:00+01:00") == instant)
        #expect(parse("2026-12-31T14:05:00.000Z") == instant)
        // With no zone it is the phone's.
        #expect(parse("2026-12-31T14:05:00") == instant)
        #expect(parse("2026-12-30T22:00:00Z") == Clock.today(22, 0).addingTimeInterval(-86400))
    }

    @Test(arguments: [
        "", "yesterday", "this morning", "at lunchtime", "muffin", "16", "6.4", "20 minutes", "ago", "at 25:00",
        "at 14:75", "at 13 pm", "at 0 am", "half", "an hour and a half ago", "at", "4 units",
    ])
    func otherWordsAreNoTime(_ words: String) {
        #expect(parse(words) == nil)
    }
}
