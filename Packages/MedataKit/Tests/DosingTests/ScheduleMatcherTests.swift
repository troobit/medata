import Foundation
import Testing
@testable import Dosing
@testable import Records

/// Which occurrence a dose saved by hand is for (dosing 11.9–11.11). Everything is in UTC on 2027-01-15.
struct ScheduleMatcherTests {
    /// Twelve hours before any of it, when every schedule here was switched on.
    private static let since = at(12, day: -1).instant
    private static let day: TimeInterval = 86_400

    private let evening = scheduled(19, 30, from: since)

    private func dose(_ time: Date, units: Int = 15, kind: InsulinKind = .basal) -> Event {
        Event(
            seq: 1, id: id(1), type: .insulin, time: time, zone: "GMT", zoneOffset: 0, value: Double(units), kind: kind.rawValue,
            mark: HandEntry.manual, detail: [:]
        )
    }

    /// The match of a dose saved at the time it is for, unless `now` is later.
    private func match(_ dose: Event, _ schedules: [ScheduledDose], now: Date? = nil) -> ScheduleMatcher.Match {
        ScheduleMatcher.match(dose: dose, schedules: schedules, now: now ?? dose.time, zone: .gmt)
    }

    private func occurrence(_ schedule: ScheduledDose, day: Int = 0) -> Occurrence {
        Occurrence(schedule: schedule.id, due: at(schedule.minuteOfDay / 60, schedule.minuteOfDay % 60, day: day).instant)
    }

    private func question(_ schedule: ScheduledDose, _ text: String, day: Int = 0) -> ScheduleMatcher.Match {
        .ask(ScheduleQuestion(occurrence: occurrence(schedule, day: day), dose: id(1), text: text))
    }

    /// The occurrence of the evening before is logged, so only the one to come is left.
    private var eveningToCome: ScheduledDose {
        scheduled(19, 30, from: Self.since, loggedThrough: at(19, 30, day: -1).instant)
    }

    // MARK: The edges

    @Test func fromAnHourBeforeItsTimeADoseIsLogged() {
        let due = occurrence(evening).due
        let asked = question(evening, "Is this your 19:30 basal?")
        #expect(match(dose(due - 60 * 60), [eveningToCome]) == .log(occurrence(evening)))
        #expect(match(dose(due - 60), [eveningToCome]) == .log(occurrence(evening)))
        #expect(match(dose(Date(milliseconds: due.milliseconds - 3_600_001)), [eveningToCome]) == asked)
        #expect(match(dose(due - 6 * 3600), [eveningToCome]) == asked)
        #expect(match(dose(Date(milliseconds: due.milliseconds - 21_600_001)), [eveningToCome]) == .none)
    }

    /// Until the next one is nearer.
    @Test(arguments: [1, 4, 15, 60])
    func aDoseWhileAnOccurrenceIsOutstandingIsForIt(units: Int) {
        let due = occurrence(evening).due
        for hours in [0.0, 0.5, 5, 11.9, 20] {
            #expect(match(dose(due + hours * 3600, units: units), [evening]) == .log(occurrence(evening)), "\(hours) h")
        }
        // Entered later, at the time it was taken.
        #expect(match(dose(due + 60, units: units), [evening], now: due + 9 * 3600) == .log(occurrence(evening)))
        #expect(match(dose(due - 45 * 60, units: units), [evening], now: due + 9 * 3600) == .log(occurrence(evening)))
    }

    /// 11.10 goes by the dose's own time, so one taken early is asked about when it is entered late too.
    @Test func aDoseTakenEarlyAndEnteredAfterTheDueTimeIsAskedAbout() {
        let due = occurrence(evening).due
        #expect(match(dose(due - 5 * 3600), [evening], now: due + 600) == question(evening, "Is this your 19:30 basal?"))
        #expect(match(dose(due - 7 * 3600), [evening], now: due + 600) == .none)
    }

    /// A dose late in one occurrence and early for the next is for the nearer.
    @Test func betweenTwoOccurrencesOfOneScheduleTheNearerIsLogged() {
        let next = occurrence(evening, day: 1).due
        #expect(match(dose(next - 30 * 60), [evening]) == .log(occurrence(evening, day: 1)))
        // Outside the hour the next can only be asked about, and logging comes first.
        #expect(match(dose(next - 2 * 3600), [evening]) == .log(occurrence(evening)))
    }

    // MARK: What never matches

    @Test func anotherKindOrAScheduleSwitchedOffNeverMatches() {
        let due = occurrence(evening).due
        let off = scheduled(19, 30, isOn: false, from: Self.since)
        for minutes in [-300.0, -60, 0, 60] {
            #expect(match(dose(due + minutes * 60, kind: .bolus), [evening]) == .none, "\(minutes) min")
            #expect(match(dose(due + minutes * 60), [off]) == .none, "\(minutes) min")
            #expect(match(dose(due + minutes * 60), []) == .none)
        }
        let bolus = scheduled(19, 30, kind: .bolus, from: Self.since)
        #expect(match(dose(due, kind: .bolus), [bolus]) == .log(occurrence(bolus)))
    }

    @Test func anOccurrenceAlreadyLoggedIsNotOffered() {
        let due = occurrence(evening).due
        let logged = scheduled(19, 30, from: Self.since, loggedThrough: due)
        for minutes in [-300.0, -60, -10, 0, 60] {
            #expect(match(dose(due + minutes * 60), [logged]) == .none, "\(minutes) min")
        }
        // The one after it is.
        #expect(match(dose(due + Self.day - 60), [logged]) == .log(occurrence(evening, day: 1)))
    }

    /// Before its first due time a dose switched on since has nothing outstanding to log.
    @Test func anOccurrenceBeforeTheScheduleWasSwitchedOnIsNotOffered() {
        let due = occurrence(evening).due
        let switchedOn = scheduled(19, 30, from: due + 60)
        #expect(match(dose(due + 120), [switchedOn]) == .none)
        #expect(match(dose(due + Self.day - 60), [switchedOn]) == .log(occurrence(evening, day: 1)))
    }

    // MARK: Several schedules

    @Test func theNearestDueTimeIsLogged() {
        let (first, second) = (scheduled(18, from: Self.since, id: 302), scheduled(19, from: Self.since, id: 303))
        for schedules in [[first, second], [second, first]] {
            #expect(match(dose(at(18, 20).instant), schedules) == .log(occurrence(first)))
            #expect(match(dose(at(18, 40).instant), schedules) == .log(occurrence(second)))
        }
    }

    /// What is stored never goes by the order the schedules are held in.
    @Test func ofTwoAsNearTheEarlierIsLoggedAndOfTwoAtOneTimeTheFirstByIdentity() {
        let (first, second) = (scheduled(18, from: Self.since, id: 302), scheduled(19, from: Self.since, id: 303))
        let (twin, other) = (scheduled(19, from: Self.since, id: 304), scheduled(19, from: Self.since, id: 303))
        for schedules in [[first, second], [second, first]] {
            #expect(match(dose(at(18, 30).instant), schedules) == .log(occurrence(first)))
        }
        for schedules in [[twin, other], [other, twin]] {
            #expect(match(dose(at(18, 40).instant), schedules) == .log(occurrence(other)))
        }
    }

    @Test func theNearestDueTimeIsAskedAbout() {
        let logged = at(23, day: -1).instant
        let (first, second) = (
            scheduled(18, from: Self.since, loggedThrough: logged, id: 302), scheduled(19, from: Self.since, loggedThrough: logged, id: 303)
        )
        for schedules in [[first, second], [second, first]] {
            #expect(match(dose(at(15).instant), schedules) == question(first, "Is this your 18:00 basal?"))
        }
    }

    /// The morning's is outstanding, seven hours back; the evening's is only five hours ahead.
    @Test func loggingOneIsPreferredToAskingAboutANearerOne() {
        let morning = scheduled(7, 30, from: Self.since, id: 302)
        for schedules in [[morning, eveningToCome], [eveningToCome, morning]] {
            #expect(match(dose(at(14, 30).instant), schedules) == .log(occurrence(morning)))
        }
    }

    @Test func theQuestionNamesTheScheduleItsTimeAndItsKind() {
        let bolus = scheduled(8, 5, kind: .bolus, from: Self.since, loggedThrough: at(8, 5, day: -1).instant)
        #expect(match(dose(at(6).instant, kind: .bolus), [bolus]) == question(bolus, "Is this your 08:05 bolus?"))
    }
}
