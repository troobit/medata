import Dosing
import Foundation
import GRDB
@testable import Medata
import Navigation
import Platform
import Records
import Testing

/// The insulin form with dosing behind it (dosing 8.1, 8.2, 8.4, 8.5, 9.1, 9.5), through its
/// model, and what the Entry page takes from `EntryPrefill` (7.12). The clock is 08:00 UTC, and
/// every ratio is 10.0 g/U.
@MainActor
struct InsulinSheetModelTests {
    private let fixture: EntryFixture
    private let settings: InsulinSettingsStore
    private let services: EntryServices
    private let reads = Reads()
    private let suite = "InsulinSheetModelTests-\(UUID())"
    private var start: Date { EntryFixture.start }

    @MainActor
    final class Reads {
        var count = 0
    }

    init() throws {
        let fixture = try EntryFixture()
        self.fixture = fixture
        let defaults = try #require(UserDefaults(suiteName: suite))
        let settings = InsulinSettingsStore(defaults: defaults)
        self.settings = settings
        for band in Band.allCases {
            try settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
        let storage = fixture.storage, reads = reads
        // The saver reads its clock off the main actor, and these tests never move the fixture's.
        let start = EntryFixture.start
        let now: @Sendable () -> Date = { start }
        let loader = DoseContextLoader(sources: DoseSources { _, _ in nil }, log: fixture.log, settings: settings)
        let schedules = ScheduledDoseStore(storage: storage, log: fixture.log, settings: settings, defaults: defaults, now: now)
        let saver = InsulinDoseSaver(schedules: schedules)
        var services = fixture.services
        services.insulinSheet = { prefill in
            reads.count += 1
            let instant = LocalInstant(start, utcOffsetMinutes: 0)
            return try await storage.database.read {
                try loadInsulinSheetContext($0, loader: loader, prefill: prefill, schedules: [], now: instant)
            }
        }
        services.saveInsulin = { dose, opening, adjust in _ = try await saver.save(dose, opening: opening, adjust: adjust) }
        self.services = services
    }

    private func model(_ configuration: EntryConfiguration = EntryConfiguration(mode: .insulin)) -> InsulinSheetModel {
        InsulinSheetModel(configuration: configuration, services: services)
    }

    private func snapshots() throws -> Int {
        try fixture.storage.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM dose_snapshot") ?? 0 }
    }

    private func insertLastDoses() throws {
        try fixture.insert(try HandEntry.insulin(units: 7, kind: .bolus, product: nil, time: start - 8 * 3600, now: start))
        try fixture.insert(try HandEntry.insulin(units: 14, kind: .basal, product: nil, time: start - 20 * 3600, now: start))
    }

    // MARK: Opening (8.1, 8.2)

    @Test func aNewDoseOpensOnTheTablesValueNamesItsSourceAndSavesAtOnce() async throws {
        let model = model()
        #expect(model.sourceLine == nil)
        await model.load()

        #expect(model.sourceLine == "U")
        #expect(model.form.saveLabel == "Save 5 U bolus")
        #expect(!model.form.holdsWork)

        try await model.save()
        let dose = try #require(try fixture.events(.insulin).first)
        #expect(dose.value == 5)
        #expect(dose.kind == "bolus")
        #expect(dose.product == "Fiasp")
        #expect(dose.time == start)
        #expect(try snapshots() == 0)
    }

    @Test func aDoseSavedAtTheCarbohydrateSourcesValueKeepsItsCalculation() async throws {
        try fixture.insert(try HandEntry.intake(carbs: 60, time: start - 600, now: start))
        let model = model()
        await model.load()

        #expect(model.sourceLine == "from 60 g at 10 g/U")
        #expect(model.form.saveLabel == "Save 6 U bolus")
        #expect(!model.offersCorrection)
        try await model.save()
        #expect(try fixture.events(.insulin).first?.value == 6)
        #expect(try snapshots() == 1)
    }

    @Test func openedFromANoBolusLineItHoldsThatSubjectsTimeAndDose() async throws {
        let intake = try fixture.insert(try HandEntry.intake(carbs: 30, time: start - 3600, now: start))
        let taken = EntryPrefill.Taken(time: nil, insulin: .unbolused(subject: intake.id, time: intake.time))
        let model = model(EntryConfiguration(mode: .insulin, taking: taken))
        await model.load()

        #expect(model.sourceLine == "for 30 g at 07:00")
        #expect(model.form.time.picked == intake.time)
        try await model.save()
        let dose = try #require(try fixture.events(.insulin).first)
        #expect(dose.value == 3)
        #expect(dose.time == intake.time)
        #expect(try snapshots() == 1)
    }

    // MARK: Kind and value (8.4)

    @Test func aSwitchOfKindBeforeTheValueIsChangedChoosesAgain() async throws {
        try insertLastDoses()
        let model = model()
        await model.load()
        #expect(model.sourceLine == "last bolus")
        #expect(model.form.fields.units.scaled == 7)

        model.form.fields.kind = .basal
        model.fieldsChanged()
        #expect(model.sourceLine == "last basal")
        #expect(model.form.saveLabel == "Save 14 U basal")
        #expect(!model.form.holdsWork)

        model.form.fields.kind = .bolus
        model.fieldsChanged()
        #expect(model.sourceLine == "last bolus")
        #expect(model.form.fields.units.scaled == 7)
    }

    @Test func onceTheValueIsChangedTheLineReadsUAndASwitchKeepsTheValueAndTheCalculation() async throws {
        try insertLastDoses()
        try fixture.insert(try HandEntry.intake(carbs: 60, time: start - 600, now: start))
        // The bolus eight hours ago is before the intake, so the carbohydrate source applies.
        let model = model()
        await model.load()
        #expect(model.sourceLine == "from 60 g at 10 g/U")
        #expect(model.opening?.working != nil)

        model.form.fields.units.type(keys: "9")
        model.fieldsChanged()
        #expect(model.sourceLine == "U")

        model.form.fields.kind = .basal
        model.fieldsChanged()
        #expect(model.sourceLine == "U")
        #expect(model.form.saveLabel == "Save 9 U basal")

        // Typed back to the opening digits, it is still the user's value. The calculation the
        // sheet opened on is kept with the bolus whatever units are saved (9.1).
        model.form.fields.kind = .bolus
        model.form.fields.units.delete()
        model.form.fields.units.type(keys: "6")
        model.fieldsChanged()
        #expect(model.sourceLine == "U")
        try await model.save()
        #expect(try fixture.events(.insulin).last?.value == 6)
        #expect(try snapshots() == 1)
    }

    @Test func aValueTypedBeforeTheContextIsReadIsKept() async {
        let model = model()
        model.form.fields.units.type(keys: "8")
        model.fieldsChanged()
        await model.load()
        #expect(model.form.fields.units.scaled == 8)
        #expect(model.sourceLine == "U")
    }

    // MARK: Correction pill (6.1)

    @Test func theCorrectionIsOfferedOnANewBolusWhileNoCarbohydrateSourceApplies() async throws {
        let model = model()
        #expect(!model.offersCorrection)
        await model.load()
        #expect(model.offersCorrection)

        model.form.fields.kind = .basal
        model.fieldsChanged()
        #expect(!model.offersCorrection)
    }

    // MARK: Editing (8.5, 9.5)

    @Test func aStoredDoseNamesNoSourceReadsNothingAndIsSavedAsAnEdit() async throws {
        let stored = try fixture.insert(try HandEntry.insulin(units: 12, kind: .bolus, product: "NovoRapid", time: start - 600, now: start))
        try fixture.insert(try HandEntry.intake(carbs: 60, time: start - 300, now: start))
        let model = model(try #require(EntryConfiguration(editing: .event(stored))))
        await model.load()

        #expect(!model.isNew)
        #expect(!model.savesThroughDosing)
        #expect(model.sourceLine == nil)
        #expect(!model.offersCorrection)
        #expect(model.context == nil)
        #expect(reads.count == 0)
        #expect(model.form.fields.units.scaled == 12)

        model.form.fields.units.type(keys: "10")
        model.fieldsChanged()
        #expect(model.sourceLine == nil)
        try await model.save()
        let doses = try fixture.events(.insulin)
        #expect(doses.map(\.id) == [stored.id])
        #expect(doses.first?.value == 10)
        #expect(try snapshots() == 0)
    }

    // MARK: What the page takes from the prefill

    @Test func thePrefillIsTakenOnceAndTheInsulinPartOnlyByTheInsulinMode() {
        let prefill = EntryPrefill()
        let subject = UUID()
        prefill.insulin = .unbolused(subject: subject, time: start - 3600)
        prefill.time = start - 60

        let taken = prefill.take()
        #expect(prefill.insulin == nil)
        #expect(prefill.time == nil)
        #expect(prefill.take() == EntryPrefill.Taken())

        let insulin = EntryConfiguration(mode: .insulin, taking: taken)
        #expect(insulin.insulin == .unbolused(subject: subject, time: start - 3600))
        #expect(insulin.time == start - 60)
        let intake = EntryConfiguration(mode: .intake, taking: taken)
        #expect(intake.insulin == nil)
        #expect(intake.time == start - 60)

        let line = EntryPrefill.Taken(time: nil, insulin: .unbolused(subject: subject, time: start - 3600))
        #expect(EntryConfiguration(mode: .insulin, taking: line).time == start - 3600)
        #expect(EntryConfiguration(mode: .glucose, taking: line).time == nil)
    }
}
