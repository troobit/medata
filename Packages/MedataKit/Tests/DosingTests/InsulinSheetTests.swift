import Foundation
import Records
import Testing
@testable import Dosing

/// The table the insulin sheet's opening value is chosen from (dosing 8.1–8.4). Each source here gives
/// other units, so a row that should not have applied shows.
struct InsulinOpeningTests {
    private let lunch = DoseSettings(ratios: [.lunch: Tenths(raw: 50)], sensitivities: [.lunch: Tenths(raw: 20)], target: Tenths(raw: 60))

    /// A dose for `grams` eaten at `time`, worked out at `reference`, with nothing else recorded.
    private func dose(for grams: Int, at time: LocalInstant = at(13), reference: LocalInstant = at(13), _ settings: DoseSettings? = nil) throws -> DoseWorking {
        try #require(DoseCalculator.calculate(DoseInputs(
            subject: Subject(id: id(100), time: time, grams: grams), reference: reference, settings: settings ?? lunch
        )))
    }

    private func correction(from glucose: Double?, _ change: (inout DoseInputs) -> Void = { _ in }) throws -> DoseWorking {
        var inputs = DoseInputs(subject: nil, reference: at(13), settings: lunch, glucose: glucose.map { reading($0, at: at(12, 55)) })
        change(&inputs)
        return try #require(DoseCalculator.calculate(inputs))
    }

    /// Every source applying at once: 15 U basal scheduled, 12 U, 8 U, 3 U, and the last doses.
    private func everySource() throws -> InsulinSheetContext {
        InsulinSheetContext(
            adjust: scheduled(19, 30), line: try dose(for: 60, at: at(13, 5)), carbohydrate: try dose(for: 40),
            correction: try correction(from: 12.4), lastUnits: [.bolus: 7, .basal: 20]
        )
    }

    private func opening(_ context: InsulinSheetContext, _ kind: InsulinKind = .bolus, markers: [String] = []) -> Opening {
        context.opening(for: kind, markers: markers, zone: .gmt)
    }

    // MARK: The rows

    @Test func row1IsTheScheduledDoseForItsOwnKind() throws {
        var context = try everySource()
        #expect(opening(context, .basal) == Opening(units: 15, sourceLine: "scheduled basal"))

        context.adjust = scheduled(8, units: 4, kind: .bolus)
        #expect(opening(context, .bolus) == Opening(units: 4, sourceLine: "scheduled bolus"))
    }

    @Test func row2IsTheDoseForTheMealOfTheLine() throws {
        var context = try everySource()
        #expect(opening(context) == Opening(units: 12, sourceLine: "for 60 g at 13:05", working: context.line))

        // In the zone the phone is in, as the line that was tapped had it.
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        #expect(context.opening(for: .bolus, markers: [], zone: kolkata).sourceLine == "for 60 g at 18:35")

        context.line = try dose(for: 2)
        #expect(context.line?.suggested == 0)
        #expect(opening(context).units == 8, "a dose of 0 U is no source")
    }

    @Test func row3IsTheDoseForTheLatestCarbohydrateWithItsMarkers() throws {
        var context = try everySource()
        context.line = nil
        #expect(opening(context) == Opening(units: 8, sourceLine: "from 40 g at 5 g/U", working: context.carbohydrate))
        #expect(opening(context, markers: ["corrected", "sonnet5.5"]).sourceLine == "from 40 g at 5 g/U · corrected · sonnet5.5")

        context.carbohydrate = try dose(for: 60, DoseSettings(ratios: [.lunch: Tenths(raw: 75)]))
        #expect(opening(context).sourceLine == "from 60 g at 7.5 g/U")
    }

    @Test func row4IsTheCorrection() throws {
        var context = try everySource()
        (context.line, context.carbohydrate) = (nil, nil)
        #expect(opening(context) == Opening(units: 3, sourceLine: "correction from 12.4", working: context.correction))

        context.correction = try correction(from: 6.4)
        #expect(context.correction?.suggested == 0)
        #expect(opening(context).units == 7, "a dose of 0 U is no source")
    }

    /// Food with no bolus is dosed for with no glucose correction. The line then names no reading:
    /// there is none, or it was not used.
    @Test func aCorrectionThatUsedNoReadingNamesNone() throws {
        let eaten: (inout DoseInputs) -> Void = { $0.carbohydrate = [intake(60, at: at(12))] }
        var context = InsulinSheetContext(correction: try correction(from: nil, eaten))
        #expect(opening(context).sourceLine == "correction")
        #expect(opening(context).working == context.correction)

        context.correction = try correction(from: 12.4) { inputs in
            eaten(&inputs)
            inputs.settings.target = nil
        }
        #expect(context.correction?.correction.reading != nil)
        #expect(opening(context).sourceLine == "correction")
    }

    @Test func row5IsTheLastDoseOfTheKind() throws {
        let context = InsulinSheetContext(lastUnits: [.bolus: 7, .basal: 20])
        #expect(opening(context, .bolus) == Opening(units: 7, sourceLine: "last bolus"))
        #expect(opening(context, .basal) == Opening(units: 20, sourceLine: "last basal"))
    }

    @Test func row6IsFiveUnitsWithNoSource() {
        let context = InsulinSheetContext(lastUnits: [.basal: 20])
        #expect(opening(context, .bolus) == Opening(units: 5, sourceLine: "U"))
        #expect(opening(InsulinSheetContext(), .basal) == Opening(units: 5, sourceLine: "U"))
    }

    // MARK: The most the sheet takes (8.3)

    /// The working keeps the figure that was worked out.
    @Test func aDoseAboveSixtyOpensOnSixty() throws {
        let large = try dose(for: 400)
        let high = try correction(from: 30) { $0.settings.sensitivities[.lunch] = Tenths(raw: 2) }
        #expect(large.suggested == 80)
        #expect(high.suggested == 120)
        for context in [InsulinSheetContext(line: large), InsulinSheetContext(carbohydrate: large), InsulinSheetContext(correction: high)] {
            #expect(opening(context).units == 60)
            #expect(try #require(opening(context).working).suggested > 60)
        }
        #expect(opening(InsulinSheetContext(correction: try correction(from: 18))).units == 6)
    }

    // MARK: The kind (8.1, 8.4)

    @Test func theSheetOpensOnBolusOrOnTheScheduledKind() {
        #expect(InsulinSheetContext().initialKind == .bolus)
        #expect(InsulinSheetContext(adjust: scheduled(19, 30)).initialKind == .basal)
        #expect(InsulinSheetContext(adjust: scheduled(8, kind: .bolus)).initialKind == .bolus)
    }

    @Test func theOtherKindIsChosenFromTheTableAgain() throws {
        var context = try everySource()
        #expect(opening(context, .bolus).sourceLine == "for 60 g at 13:05")
        context.adjust = nil
        // No suggested dose is for basal.
        #expect(opening(context, .basal) == Opening(units: 20, sourceLine: "last basal"))
    }
}

/// What the sheet reads as it opens, and whether it opens by itself (dosing 7.12, 8.1–8.3, 8.6). It is
/// 13:00 UTC; every ratio is 10.0 g/U.
final class InsulinSheetContextTests {
    private let suite = "InsulinSheetContextTests-\(UUID())"
    private let settings: InsulinSettingsStore
    private let database: DosingDatabase
    private let schedules: ScheduledDoseStore
    private let glucose = StubGlucose()
    private let now = at(13)

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        settings = InsulinSettingsStore(defaults: defaults)
        database = try DosingDatabase(zone: .gmt)
        schedules = ScheduledDoseStore(storage: database.storage, log: database.log, settings: settings, defaults: defaults)
        for band in Band.allCases {
            try settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private var loader: DoseContextLoader {
        DoseContextLoader(log: database.log, sources: glucose.sources, settings: settings)
    }

    private func load(_ prefill: InsulinPrefill? = nil) throws -> InsulinSheetContext {
        try database.read { try loadInsulinSheetContext($0, loader: loader, schedules: schedules, prefill: prefill, now: now) }
    }

    private func time(_ minutes: Double) -> Date { now.adding(minutes: minutes).instant }

    @discardableResult
    private func eat(_ grams: Double?, _ minutes: Double, _ type: EventType = .intake) throws -> Event {
        try database.insert(type, at: time(minutes), value: grams)
    }

    @discardableResult
    private func take(_ units: Double, _ minutes: Double, _ kind: InsulinKind = .bolus) throws -> Event {
        try database.insert(.insulin, at: time(minutes), value: units, kind: kind.rawValue)
    }

    // MARK: The carbohydrate source (8.3)

    @Test(arguments: [EventType.meal, .intake], [-45.0, 0])
    func theLatestMealOrIntakeWithinThe45MinutesApplies(type: EventType, minutes: Double) throws {
        try eat(20, -300)
        let latest = try eat(60, minutes, type)

        let working = try #require(try load().carbohydrate)

        #expect(working.subject == Subject(id: latest.id, time: now.adding(minutes: minutes), grams: 60))
        #expect(working.reference == now)
        #expect(working.suggested >= 6)
    }

    @Test func oneOf46MinutesDoesNot() throws {
        try eat(60, -46)
        #expect(try load().carbohydrate == nil)
        try eat(60, -45)
        #expect(try load().carbohydrate != nil)
    }

    /// The latest decides, and an earlier one does not stand in for it.
    @Test func aLatestWithNoTotalOrNoCarbohydrateDoesNotApply() throws {
        try eat(60, -20)
        let sweetener = try eat(0, -10)
        #expect(try load().carbohydrate?.subject?.id == sweetener.id, "the 60 g is still to be covered")
        try eat(nil, -5, .meal)
        #expect(try load().carbohydrate == nil)
    }

    @Test func aBolusTimedAfterItStopsIt() throws {
        try eat(60, -20)
        try take(1, -21)
        try take(1, -20)
        try take(15, -10, .basal)
        #expect(try load().carbohydrate != nil)
        try take(1, -19)
        #expect(try load().carbohydrate == nil)
    }

    @Test func aSuggestedDoseOf0UStopsIt() throws {
        try eat(60, -20)
        try take(6, -20)
        #expect(try load().carbohydrate == nil)
        #expect(try load().opening(for: .bolus, markers: [], zone: .gmt).sourceLine == "last bolus")
    }

    // MARK: The other sources

    @Test func theLineIsWorkedOutAtItsOwnTime() throws {
        let missed = try eat(60, -120)
        try take(4, -180)

        let context = try load(.unbolused(subject: missed.id, time: missed.time))

        let line = try #require(context.line)
        #expect(line.subject == Subject(id: missed.id, time: now.adding(minutes: -120), grams: 60))
        #expect(line.reference == now.adding(minutes: -120))
        #expect(context.correction?.reference == now)
        #expect(glucose.asked == [now.instant, missed.time])
        #expect(context.initialKind == .bolus)
        #expect(context.adjust == nil)
    }

    @Test func aLineWhoseMealWasDeletedIsNoSource() throws {
        #expect(try load(.unbolused(subject: UUID(), time: now.instant)).line == nil)
    }

    @Test func adjustIsTheScheduleAsItStands() throws {
        let dose = ScheduledDose(minuteOfDay: 720, units: 13, kind: .basal, isOn: true)
        try schedules.add(dose)
        let occurrence = Occurrence(schedule: dose.id, due: time(-60))

        let context = try load(.adjust(occurrence))
        #expect(context.initialKind == .basal)
        #expect(context.opening(for: .basal, markers: [], zone: .gmt) == Opening(units: 13, sourceLine: "scheduled basal"))

        schedules.delete(dose.id)
        #expect(try load(.adjust(occurrence)).adjust == nil)
    }

    @Test func theCorrectionHasNoSubjectAndThePresentAsItsReference() throws {
        try settings.set(\.target, to: Tenths(raw: 60))
        try settings.set(\.sensitivities[.lunch], to: Tenths(raw: 20))
        glucose.reading = reading(12.4, at: at(12, 55))

        let correction = try #require(try load().correction)

        #expect(correction.subject == nil)
        #expect(correction.reference == now)
        #expect(correction.suggested == 3)
    }

    /// By the time a dose is for, not the order it was entered in.
    @Test func theLastDoseOfEachKindIsTheOneWithTheLatestTime() throws {
        #expect(try load().lastUnits.isEmpty)
        try take(9, -600)
        try take(4, -900)
        try take(20, -1400, .basal)
        #expect(try load().lastUnits == [.bolus: 9, .basal: 20])
        try take(22, -1500, .basal)
        try take(3, -500)
        #expect(try load().lastUnits == [.bolus: 3, .basal: 20])
    }

    // MARK: Opening by itself (8.6)

    private func offers(_ subject: UUID) throws -> Bool {
        try database.read { try shouldOfferBolus($0, loader: loader, subject: subject, now: now) }
    }

    @Test(arguments: [(-46.0, false), (-45, true), (0, true), (1, false)])
    func aDoseIsOfferedForWhatWasEatenInTheLast45Minutes(minutes: Double, offered: Bool) throws {
        #expect(try offers(eat(60, minutes).id) == offered)
        #expect(try offers(eat(60, minutes, .meal).id) == offered)
    }

    @Test func noDoseIsOfferedBelow1UOrForWhatIsNotAMealOrIntake() throws {
        #expect(try offers(eat(4, 0).id) == false)
        #expect(try offers(eat(nil, 0, .meal).id) == false)
        #expect(try offers(take(4, 0).id) == false)
        #expect(try offers(UUID()) == false)
    }

    /// 0.5 U is rounded to 1 U (1.2).
    @Test func aDoseThatRoundsTo1UIsOffered() throws {
        #expect(try offers(eat(5, 0).id))
    }
}
