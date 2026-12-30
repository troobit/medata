import Foundation
import Testing
import Voice

struct SpokenTimeTests {
    private func parse(_ words: String, now: Date = Clock.now) -> Date? {
        SpokenTime.parse(words, now: now, zone: Clock.zone)
    }

    @Test(arguments: [
        ("now", 0), ("just now", 0), ("twenty minutes ago", 20), ("20 min ago", 20), ("20 mins ago.", 20), ("an hour ago", 60),
        ("half an hour ago", 30), ("a quarter of an hour ago", 15), ("three quarters of an hour ago", 45), ("2 hours ago", 120),
        ("a couple of hours ago", 120), ("an hour and a half ago", 90), ("one and a half hours ago", 90),
        ("1½ hours ago", 90), ("an hour and ten minutes ago", 70), ("1 hour 20 minutes ago", 80), ("about 20 minutes ago", 20),
        ("a hundred and twenty minutes ago", 120), ("Twenty-five minutes ago", 25),
    ]) func readsHowLongAgo(words: String, minutes: Double) {
        #expect(parse(words) == Clock.ago(minutes))
    }

    @Test(arguments: [
        ("at 14:05", 14, 5), ("14:05", 14, 5), ("at 2 pm", 14, 0), ("2 p.m.", 14, 0), ("at 2pm", 14, 0), ("at 2:05 pm", 14, 5),
        ("at 8 am", 8, 0), ("at 12 am", 0, 0), ("at 12 pm", 12, 0), ("at midday", 12, 0), ("at half one", 13, 30),
        ("at half past one", 13, 30), ("at quarter past two", 14, 15), ("at a quarter to two", 13, 45), ("at ten past two", 14, 10),
        ("at 2 o'clock", 14, 0), ("at one thirty", 13, 30), ("at two oh five", 14, 5), ("at 8 in the morning", 8, 0),
        ("at 8 this morning", 8, 0), ("at 2 pm today", 14, 0), ("at 08:05", 8, 5), ("at 0:10", 0, 10),
    ]) func readsAClockTime(words: String, hour: Int, minute: Int) {
        #expect(parse(words) == Clock.today(hour, minute))
    }

    @Test(arguments: [("at 14:21", 14, 21), ("at 3 pm", 15, 0), ("at 23:00", 23, 0), ("at 8 this evening", 20, 0)])
    func aLaterClockTimeComesBackLater(words: String, hour: Int, minute: Int) throws {
        let time = try #require(parse(words))
        #expect(time == Clock.today(hour, minute))
        #expect(time > Clock.now)
    }

    /// `eight` at 19:00 was this morning, at 21:00 this evening, and at 07:00 it is still to come.
    @Test func anHourWithNoHalfOfTheDayIsTheLastThatPassed() {
        #expect(parse("at eight", now: Clock.today(19, 0)) == Clock.today(8, 0))
        #expect(parse("at eight", now: Clock.today(21, 0)) == Clock.today(20, 0))
        #expect(parse("at eight", now: Clock.today(7, 0)) == Clock.today(8, 0))
    }

    @Test func readsISO8601() {
        #expect(parse("2026-12-31T14:05:00Z") == Clock.today(14, 5))
        #expect(parse("2026-12-31T14:05:00.000Z") == Clock.today(14, 5))
        #expect(parse("2026-12-31T15:05:00+01:00") == Clock.today(14, 5))
        // With no zone it is the phone's own.
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        for words in ["2026-12-31T14:05:00", "2026-12-31T14:05"] {
            #expect(parse(words) == Clock.today(14, 5))
            #expect(SpokenTime.parse(words, now: Clock.now, zone: sydney) == Clock.today(3, 5))
        }
    }

    @Test(arguments: [
        "", "yesterday", "yesterday at 2 pm", "a while ago", "a few minutes ago", "two or three hours ago", "a day and 2 hours ago",
        "ago", "at lunch", "this morning", "at 25:00", "in ten minutes", "twenty minutes", "a muffin", "at 2 and a half",
    ]) func otherWordsAreNoTime(words: String) {
        #expect(parse(words) == nil)
    }
}
