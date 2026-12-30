import Dosing
import Foundation
import GRDB
@testable import Medata
import Navigation
import Records
import Testing

/// The insulin form of a new dose, and what opens it (dosing 6.1, 7.12, 8.1–8.6, 9.1, 11.6, 11.10).
/// Every ratio is 10.0 g/U, so a dose is the same in any zone.
@MainActor
struct InsulinFormTests {
    private let fixture: EntryFixture
    private var start: Date { EntryFixture.start }

    init() throws {
        fixture = try EntryFixture()
        for band in Band.allCases {
            try fixture.settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
    }

    // MARK: Helpers

    /// The form as the sheet shows it once its sources are read.
    private func form(_ prefill: InsulinPrefill? = nil, services: EntryServices? = nil) async -> InsulinFormModel {
        let configuration = EntryConfiguration(mode: .insulin, carrying: EntryPrefill.Carried(insulin: prefill))
        let model = InsulinFormModel(configuration: configuration, services: services ?? fixture.services)
        await model.fill()
        return model
    }

    @discardableResult
    private func eat(_ grams: Double, minutesAgo minutes: Double = 0) throws -> Event {
        try fixture.insert(EventDraft(type: .intake, time: start - minutes * 60, value: grams, mark: "manual"))
    }

    @discardableResult
    private func take(_ units: Double, _ kind: InsulinKind, minutesAgo minutes: Double) throws -> Event {
        try fixture.insert(EventDraft(type: .insulin, time: start - minutes * 60, value: units, kind: kind.rawValue, mark: "manual"))
    }

    private func count(_ table: String) throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM \(table)") ?? 0 }
    }

    /// A basal dose due every day at the minute `minutes` after the start.
    private func schedule(minutesAhead minutes: Double, units: Int = 15) throws -> ScheduledDose {
        let time = Calendar.current.dateComponents([.hour, .minute], from: start + minutes * 60)
        let dose = ScheduledDose(minuteOfDay: (time.hour ?? 0) * 60 + (time.minute ?? 0), units: units, kind: .basal, isOn: true)
        try fixture.schedules.add(dose)
        return dose
    }

    // MARK: The opening value (8.1–8.5)

    @Test func aNewDoseOpensOnItsSourceAndSavesAtOnceWithItsCalculation() async throws {
        try eat(60, minutesAgo: 10)
        let model = await form()

        #expect(model.form.fields == InsulinFields(units: InsulinFields.units(6), kind: .bolus))
        #expect(model.sourceLine == "from 60 g at 10 g/U")
        #expect(model.form.saveLabel == "Save 6 U bolus")
        #expect(!model.form.holdsWork)

        fixture.clock.now = start + 60
        try await model.save()

        let dose = try #require(try fixture.events(.insulin).first)
        #expect(dose.value == 6)
        #expect(dose.time == start + 60, "the moment of the save")
        #expect(dose.product == "Fiasp")
        #expect(try count("dose_snapshot") == 1)
    }

    @Test func aFormShowsNoSourceUntilItIsRead() async {
        let model = InsulinFormModel(configuration: EntryConfiguration(mode: .insulin), services: fixture.services)
        #expect(model.sourceLine == "U")
        #expect(!model.form.canSave)
        await model.fill()
        #expect(model.sourceLine == "U")
        #expect(model.form.saveLabel == "Save 5 U bolus")
    }

    @Test func aSwitchOfKindChoosesAgainUntilTheValueIsChanged() async throws {
        try eat(60, minutesAgo: 10)
        try take(20, .basal, minutesAgo: 1000)
        let model = await form()

        model.select(.basal)
        #expect(model.form.saveLabel == "Save 20 U basal")
        #expect(model.sourceLine == "last basal")
        model.select(.bolus)
        #expect(model.form.saveLabel == "Save 6 U bolus")
        #expect(model.sourceLine == "from 60 g at 10 g/U")
        #expect(!model.form.holdsWork, "it is as it opened")

        // The first digit replaces the value.
        model.form.fields.units.type(keys: "8")
        #expect(model.sourceLine == "U")
        model.select(.basal)
        #expect(model.form.saveLabel == "Save 8 U basal")
        #expect(model.sourceLine == "U")
    }

    /// 6 U was suggested and 5 U taken: that is what the snapshot is for (9.1).
    @Test func aChangedValueIsStillStoredWithTheCalculationTheSheetOpenedWith() async throws {
        try eat(60, minutesAgo: 10)
        let model = await form()
        model.form.fields.units.type(keys: "5")

        try await model.save()

        #expect(try fixture.events(.insulin).first?.value == 5)
        let suggested = try await fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT suggested_units FROM dose_snapshot") }
        #expect(suggested == 6)
    }

    @Test func aBasalDoseSwitchedToFromACalculationHasNone() async throws {
        try eat(60, minutesAgo: 10)
        let model = await form()
        model.select(.basal)
        try await model.save()
        #expect(try fixture.events(.insulin).first?.kind == "basal")
        #expect(try count("dose_snapshot") == 0)
    }

    @Test func aStoredDoseNamesNoSourceAndIsSavedByRecordsAlone() async throws {
        let schedule = try schedule(minutesAhead: 30)
        try eat(60, minutesAgo: 10)
        let stored = try take(20, .basal, minutesAgo: 20)
        let model = InsulinFormModel(configuration: try #require(EntryConfiguration(editing: .event(stored))), services: fixture.services)
        await model.fill()

        #expect(model.sourceLine == nil)
        #expect(model.form.saveLabel == "Save 20 U basal")
        model.select(.bolus)
        #expect(model.form.saveLabel == "Save 20 U bolus", "a switch of kind chooses nothing")
        #expect(model.sourceLine == nil)
        #expect(model.shown(.correction(from: 12.4)) == nil)
        model.select(.basal)
        model.form.fields.units.type(keys: "18")
        try await model.save()

        #expect(try fixture.events(.insulin).map(\.value) == [18])
        #expect(try count("dose_snapshot") + count("insulin_schedule_link") == 0)
        #expect(fixture.schedules.all().first { $0.id == schedule.id } != nil)
    }

    @Test func aFailedReadLeavesAFormThatCanBeTypedIn() async throws {
        try fixture.breakWrites()
        let model = await form()
        #expect(model.sourceLine == "U")
        model.form.fields.units.type(keys: "4")
        #expect(model.form.saveLabel == "Save 4 U bolus")
        await #expect(throws: (any Error).self) { try await model.save() }
        #expect(model.form.holdsWork)
    }

    // MARK: The prefills (7.12, 11.6)

    @Test func aNoBolusLineOpensAtItsMealsTimeWhichTheSaveStores() async throws {
        let missed = try eat(60, minutesAgo: 120)
        let model = await form(.unbolused(subject: missed.id, time: missed.time))

        #expect(model.sourceLine == "for 60 g at \(EventText.time(missed.time))")
        #expect(model.form.time.picked == missed.time)
        #expect(!model.form.holdsWork)

        fixture.clock.now = start + 60
        try await model.save()
        #expect(try fixture.events(.insulin).map(\.time) == [missed.time])
        #expect(try fixture.events(.insulin).map(\.value) == [6])
        #expect(try count("dose_snapshot") == 1)
    }

    @Test func theTimeOfANoBolusLineCanBeChanged() async throws {
        let missed = try eat(60, minutesAgo: 120)
        let model = await form(.unbolused(subject: missed.id, time: missed.time))
        model.form.pick(start - 6000)
        try await model.save()
        #expect(try fixture.events(.insulin).map(\.time) == [start - 6000])
    }

    @Test func adjustOpensOnTheScheduledDoseAndItsSaveLogsIt() async throws {
        let dose = try schedule(minutesAhead: 60, units: 13)
        fixture.clock.now = start + 7200
        let due = try #require(ScheduleClock.outstanding(dose, now: fixture.clock.now, zone: .current))
        let model = await form(.adjust(due))

        #expect(model.form.saveLabel == "Save 13 U basal")
        #expect(model.sourceLine == "scheduled basal")
        model.form.fields.units.type(keys: "12")
        try await model.save()

        #expect(try fixture.events(.insulin).map(\.value) == [12])
        #expect(try count("insulin_schedule_link") == 1)
        let logged = try #require(fixture.schedules.all().first { $0.id == dose.id })
        #expect(ScheduleClock.outstanding(logged, now: fixture.clock.now, zone: .current) == nil)
    }

    /// What an open carries is for the mode it was set for, wherever the mode menu goes.
    @Test func aPrefillReachesItsOwnModeOnly() {
        let subject = UUID()
        let carried = EntryPrefill.Carried(time: start - 60, insulin: .unbolused(subject: subject, time: start - 7200))
        func configuration(_ mode: EntryMode) -> EntryConfiguration { EntryConfiguration(mode: mode, carrying: carried) }

        #expect(configuration(.intake).time == start - 60)
        #expect(configuration(.carbohydrate).time == start - 60)
        #expect(configuration(.carbohydrate).insulin == nil)
        #expect(configuration(.insulin).insulin == .unbolused(subject: subject, time: start - 7200))
        #expect(configuration(.insulin).time == start - 7200)
        for mode in [EntryMode.glucose, .activity] {
            #expect(configuration(mode).time == nil)
            #expect(configuration(mode).insulin == nil)
        }
        #expect(EntryConfiguration(mode: .insulin, carrying: EntryPrefill.Carried(time: start)).time == nil)
    }

    @Test func aPrefillIsTakenOnce() {
        let prefill = EntryPrefill()
        #expect(prefill.take() == nil)
        prefill.insulin = .unbolused(subject: UUID(), time: start)
        #expect(prefill.take()?.insulin != nil)
        #expect(prefill.insulin == nil)
        #expect(prefill.take() == nil)
    }

    // MARK: The correction's pill (6.1)

    @Test func theCorrectionShowsOnANewBolusWithEveryInputAndNoRecentFood() async throws {
        let (high, level) = (DoseWorking.correction(from: 12.4), DoseWorking.correction(from: 6))
        #expect(high?.suggested == 3)
        #expect(level?.suggested == 0)
        let model = await form()
        #expect(model.shown(high) == high)
        #expect(model.shown(level) == level, "0 U is shown")
        #expect(model.shown(nil) == nil)
        #expect(model.shown(.correction(from: 12.4, target: nil)) == nil)
        #expect(model.shown(.correction(from: nil)) == nil)

        model.select(.basal)
        #expect(model.shown(high) == nil)

        try eat(60, minutesAgo: 10)
        #expect(await form().shown(high) == nil)
    }

    // MARK: The question (11.10)

    @Test func aDoseTakenEarlyLeavesItsQuestionWithTheShell() async throws {
        let dose = try schedule(minutesAhead: 120)
        var asked: [ScheduleQuestion] = []
        var services = fixture.services
        services.ask = { asked.append($0) }
        let model = await form(services: services)
        model.select(.basal)

        try await model.save()

        let question = try #require(asked.first)
        #expect(asked.count == 1)
        #expect(question.occurrence.schedule == dose.id)
        #expect(question.text == "Is this your \(EventText.time(start + 7200)) basal?")
        #expect(try count("insulin_schedule_link") == 0)

        services.confirm(question)
        #expect(try count("insulin_schedule_link") == 1)
    }

    // MARK: Opening by itself (8.6)

    @Test(arguments: [(60.0, 0.0, true), (60, 45, true), (60, 46, false), (4, 0, false)])
    func theInsulinModeOpensForRecentFoodWithADose(grams: Double, minutesAgo: Double, opens: Bool) async throws {
        let router = AppRouter()
        router.open(.entry(.carbohydrate))
        let meal = try eat(grams, minutesAgo: minutesAgo)

        await fixture.services.offerBolus(for: meal.id, through: router)

        // The form closes first, and the insulin mode takes its place.
        #expect(router.dismissing == (opens ? .entry(.carbohydrate) : nil))
        router.didDismiss(.entry(.carbohydrate))
        #expect(router.surfaces == (opens ? [.entry(.insulin)] : []))
    }

    /// A new intake is offered a dose once its form holds no work, or the router would keep the form.
    @Test func aNewIntakeIsHandedOnAfterItsFormHoldsNoWorkAndAnEditIsNot() async throws {
        var order: [String] = []
        var services = fixture.services
        services.afterCarbohydrateSave = { _ in order.append("saved") }
        let event = try eat(60)

        await services.finish([.event(event)], editing: false) { order.append("holds \($0)") }
        await services.finish([.event(event)], editing: true) { order.append("holds \($0)") }

        #expect(order == ["holds false", "saved", "holds false"])
    }
}

private extension DoseWorking {
    /// A correction at 2.0 mmol/L per U with nothing else recorded.
    static func correction(from glucose: Double?, target: Tenths? = Tenths(raw: 60)) -> DoseWorking? {
        let present = LocalInstant(EntryFixture.start, in: .gmt)
        return DoseCalculator.calculate(DoseInputs(
            subject: nil, reference: present, settings: DoseSettings(sensitivities: [.breakfast: Tenths(raw: 20)], target: target),
            glucose: glucose.map {
                GlucoseReading(seq: 1, value: Tenths(raw: Int(($0 * 10).rounded())), time: present.instant - 300, provenance: .bgl)
            }
        ))
    }
}
