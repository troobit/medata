import Foundation
import Records
import Testing
@testable import Dosing

/// Which occurrence a dose saved by hand logs, or is asked about (11.9 to 11.11). Each schedule
/// took effect at 00:00 on 2027-01-15 in Dublin, which is on UTC that month.
struct ScheduleMatcherTests {
    private typealias Match = ScheduleMatcher.Match

    private let evening = schedule(1, 19, 30)
    private let morning = schedule(2, 7, 30)

    /// The match for a dose entered at `now`, timed then unless the test backdates it.
    private func match(
        _ kind: InsulinKind = .basal, at time: Date? = nil, now: Date, _ schedules: [ScheduledDose]
    ) -> Match {
        let dose = ScheduleMatcher.Dose(id: id(50), kind: kind, time: time ?? now)
        return ScheduleMatcher.match(dose: dose, schedules: schedules, now: now, zone: dublin)
    }

    private func occurrence(_ dose: ScheduledDose, _ due: Date) -> Occurrence {
        Occurrence(schedule: dose.id, due: due)
    }

    private func question(_ dose: ScheduledDose, _ due: Date) -> Match {
        .ask(ScheduleQuestion(occurrence: occurrence(dose, due), dose: id(50), schedule: dose))
    }

    // MARK: The edges (11.9, 11.10)

    @Test
    func aDoseUpTo60MinutesBeforeTheDueTimeLogsIt() {
        let due = utc(0, 19, 30)
        #expect(match(now: due - 3600, [evening]) == .log(occurrence(evening, due)))
        #expect(match(now: due - 60, [evening]) == .log(occurrence(evening, due)))
    }

    @Test
    func aDoseMoreThan60MinutesAndUpTo6HoursBeforeIsAskedAbout() {
        let due = utc(0, 19, 30)
        #expect(match(now: due - 3600 - 0.001, [evening]) == question(evening, due))
        #expect(match(now: due - 6 * 3600, [evening]) == question(evening, due))
    }

    @Test
    func aDoseMoreThan6HoursBeforeIsUnrelated() {
        #expect(match(now: utc(0, 19, 30) - 6 * 3600 - 0.001, [evening]) == .none)
    }

    @Test
    func theQuestionNamesTheSchedule() {
        guard case .ask(let asked) = match(now: utc(0, 16), [evening]) else {
            Issue.record("no question")
            return
        }
        #expect(asked.text == "Is this your 19:30 basal?")
        #expect(asked.dose == id(50))
        #expect(asked.occurrence == occurrence(evening, utc(0, 19, 30)))

        let bolus = schedule(3, 8, 5, kind: .bolus)
        #expect(match(.bolus, now: utc(0, 5), [bolus]) == question(bolus, utc(0, 8, 5)))
        #expect(ScheduleQuestion(occurrence: occurrence(bolus, utc(0, 8, 5)), dose: id(50), schedule: bolus).text == "Is this your 08:05 bolus?")
    }

    // MARK: While outstanding (11.9)

    /// The matcher is not given the units, so they cannot matter.
    @Test
    func aDoseTimedWhileAnOccurrenceIsOutstandingLogsIt() {
        let due = utc(0, 7, 30)
        #expect(match(now: due, [morning]) == .log(occurrence(morning, due)))
        #expect(match(now: utc(0, 16), [morning]) == .log(occurrence(morning, due)))
        #expect(match(now: utc(1, 6), [morning]) == .log(occurrence(morning, due)))
    }

    /// Entered after the due time and timed before it: the same windows, on the dose's own time.
    @Test
    func aBackdatedDoseIsMatchedOnItsOwnTime() {
        let due = utc(0, 7, 30), now = utc(0, 9)
        #expect(match(at: due - 3600, now: now, [morning]) == .log(occurrence(morning, due)))
        #expect(match(at: due - 3 * 3600, now: now, [morning]) == question(morning, due))
        #expect(match(at: due - 7 * 3600, now: now, [morning]) == .none)
    }

    // MARK: What never matches

    @Test
    func aScheduleOfTheOtherKindNeverMatches() {
        #expect(match(.bolus, now: utc(0, 19), [evening]) == .none)
        #expect(match(.bolus, now: utc(0, 16), [evening]) == .none)
        #expect(match(.bolus, now: utc(0, 8), [morning]) == .none)
    }

    @Test
    func aScheduleSwitchedOffNeverMatches() {
        let off = schedule(1, 19, 30, isOn: false)
        #expect(match(now: utc(0, 19), [off]) == .none)
        #expect(match(now: utc(0, 16), [off]) == .none)
        #expect(match(now: utc(0, 20), [off]) == .none)
    }

    @Test
    func noSchedulesGiveNoMatch() {
        #expect(match(now: utc(0, 19), []) == .none)
    }

    /// An occurrence already logged is not offered (11.11).
    @Test
    func anOccurrenceAlreadyLoggedIsNotOffered() {
        let loggedEarly = schedule(1, 19, 30, logged: utc(0, 19, 30))
        #expect(match(now: utc(0, 19), [loggedEarly]) == .none)
        #expect(match(now: utc(0, 16), [loggedEarly]) == .none)

        let logged = schedule(2, 7, 30, logged: utc(0, 7, 30))
        #expect(match(now: utc(0, 8), [logged]) == .none)
        // The one after it is offered as usual.
        #expect(match(now: utc(1, 7), [logged]) == .log(occurrence(logged, utc(1, 7, 30))))
    }

    // MARK: Several schedules (11.9, 11.10)

    @Test
    func ofSeveralToLogTheDueInstantNearestTheDoseIsChosen() {
        let later = schedule(3, 20, 0)
        #expect(match(now: utc(0, 19, 10), [later, evening]) == .log(occurrence(evening, utc(0, 19, 30))))
        #expect(match(now: utc(0, 19, 10), [evening, later]) == .log(occurrence(evening, utc(0, 19, 30))))
        // 19:50 is 20 minutes after one and 10 before the other.
        #expect(match(now: utc(0, 19, 50), [evening, later]) == .log(occurrence(later, utc(0, 20))))

        // An outstanding occurrence 30 minutes back against one coming in 20.
        let soon = schedule(4, 8, 20)
        #expect(match(now: utc(0, 8), [morning, soon]) == .log(occurrence(soon, utc(0, 8, 20))))
        #expect(match(now: utc(0, 7, 50), [morning, soon]) == .log(occurrence(morning, utc(0, 7, 30))))
    }

    @Test
    func ofSeveralToAskAboutTheDueInstantNearestTheDoseIsChosen() {
        let later = schedule(3, 21, 0)
        #expect(match(now: utc(0, 16), [later, evening]) == question(evening, utc(0, 19, 30)))
        #expect(match(now: utc(0, 16), [evening, later]) == question(evening, utc(0, 19, 30)))
    }

    /// One schedule to log and a nearer one only to ask about: the dose logs.
    @Test
    func loggingIsPreferredToAsking() {
        let afternoon = schedule(3, 17, 15)
        #expect(match(now: utc(0, 16, 30), [evening, afternoon]) == .log(occurrence(afternoon, utc(0, 17, 15))))
        // The outstanding morning dose is 8 hours back, the evening one 3.5 hours ahead.
        #expect(match(now: utc(0, 16), [evening, morning]) == .log(occurrence(morning, utc(0, 7, 30))))
    }

    /// Seeded random schedules and doses: a logged occurrence is on, of the dose's kind, not
    /// logged, and due no more than 60 minutes after the dose; one asked about is due more than
    /// 60 minutes and no more than 6 hours after it.
    @Test(arguments: 0..<200 as Range<UInt64>)
    func aMatchAlwaysMeetsItsCondition(seed: UInt64) throws {
        var random = SeededRandom(seed: seed)
        let schedules = (1...4).map { number in
            schedule(
                number, Int.random(in: 0..<24, using: &random), Int.random(in: 0..<60, using: &random),
                kind: Bool.random(using: &random) ? .basal : .bolus, isOn: Int.random(in: 0..<4, using: &random) > 0,
                logged: Bool.random(using: &random) ? utc(0, Int.random(in: 0..<48, using: &random)) : nil
            )
        }
        let now = utc(0, 0, Int.random(in: 1..<2880, using: &random))
        let time = now - Double(Int.random(in: 0..<600, using: &random)) * 60
        let kind: InsulinKind = Bool.random(using: &random) ? .basal : .bolus

        let found: (occurrence: Occurrence, early: ClosedRange<TimeInterval>)
        switch match(kind, at: time, now: now, schedules) {
        case .log(let occurrence): found = (occurrence, -.infinity...3600)
        case .ask(let question): found = (question.occurrence, 3600.001...6 * 3600)
        case .none: return
        }
        let dose = try #require(schedules.first { $0.id == found.occurrence.schedule })
        #expect(dose.isOn)
        #expect(dose.kind == kind)
        #expect(!dose.hasLogged(found.occurrence.due))
        #expect(found.early.contains(found.occurrence.due.timeIntervalSince(time)))
    }
}
