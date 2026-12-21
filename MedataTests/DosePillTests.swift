import Dosing
import Foundation
@testable import Medata
import Navigation
import Platform
import Records
import Testing

/// What feeds the dose pill on the carbohydrate amount form, and what a `no bolus recorded` line
/// does (dosing 2.2, 6.1, 6.2, 7.12; decisions Q20, Q24).
@MainActor
struct DosePillTests {
    private let fixture: EntryFixture
    private let dublin = TimeZone(identifier: "Europe/Dublin") ?? .gmt

    init() throws {
        fixture = try EntryFixture()
    }

    @Test func thePillShowsWholeUnitsAndZero() {
        #expect(DosePill.text(4) == "4 U")
        #expect(DosePill.text(0) == "0 U")
    }

    // MARK: The amount form's subject and reference

    @Test func aNewEntryIsWorkedOutForThePresentMomentAndItsSubjectKeepsTheTimeTheFormShows() {
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: fixture.services)
        guard case .present = model.doseReference else {
            Issue.record("a new entry's reference is the present moment")
            return
        }
        #expect(model.doseSubject(zone: dublin) == Subject(time: LocalInstant(EntryFixture.start, utcOffsetMinutes: 0), grams: nil))

        model.fields.carbs.type(keys: "62")
        #expect(model.doseSubject(zone: dublin).grams == 62)

        // Backdated: the subject moves, and takes the zone's offset at its own time.
        let summer = EntryFixture.start - 200 * 86_400
        model.pick(summer)
        #expect(model.doseSubject(zone: dublin) == Subject(time: LocalInstant(summer, utcOffsetMinutes: 60), grams: 62))
    }

    @Test func anEditedIntakeIsWorkedOutAtItsOwnTimeWithItsStoredOffsetAndIdentity() throws {
        let stored = try fixture.insert(try HandEntry.intake(carbs: 30, time: EntryFixture.start - 3600, now: EntryFixture.start))
        let configuration = try #require(EntryConfiguration(editing: .event(stored)))
        let model = EntryFormModel<CarbohydrateAmount>(configuration: configuration, services: fixture.services)
        let time = LocalInstant(stored.time, utcOffsetMinutes: stored.zoneOffset)

        guard case .at(let reference) = model.doseReference else {
            Issue.record("an edit's reference is the record's time")
            return
        }
        #expect(reference == time)
        // Whatever zone the device is now in.
        #expect(model.doseSubject(zone: TimeZone(secondsFromGMT: 9 * 3600) ?? .gmt) == Subject(id: stored.id, time: time, grams: 30))
    }

    // MARK: The model the app makes

    @Test func theSuggestedDoseFollowsTheSubjectAndIsAbsentWithNoAmount() async throws {
        let suite = "DosePillTests-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = InsulinSettingsStore(defaults: try #require(UserDefaults(suiteName: suite)))
        for band in Band.allCases {
            try settings.set(\.ratios[band], to: Tenths(raw: 100))
        }
        let loader = DoseContextLoader(sources: DoseSources { _, _ in nil }, log: fixture.log, settings: settings)
        let dose = SuggestedDoseModel(storage: fixture.storage, loader: loader, reference: .present)
        let model = EntryFormModel<CarbohydrateAmount>(configuration: EntryConfiguration(mode: .carbohydrate), services: fixture.services)

        #expect(dose.working == nil)
        model.fields.carbs.type(keys: "60")
        dose.subject = model.doseSubject()
        // The first read arrives a moment after the model is made.
        for _ in 0..<500 where dose.working == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(dose.working?.suggested == 6)

        for _ in 0..<2 { model.fields.carbs.delete() }
        dose.subject = model.doseSubject()
        #expect(dose.working == nil)
    }

    // MARK: A `no bolus recorded` line (7.12)

    @Test func aNoBolusRecordedLineSetsThePrefillAndOpensTheInsulinMode() {
        let prefill = EntryPrefill()
        let router = AppRouter()
        let subject = UUID()

        DoseWorkingPage.openInsulin(subject: subject, time: EntryFixture.start, prefill: prefill, router: router)

        #expect(prefill.insulin == .unbolused(subject: subject, time: EntryFixture.start))
        #expect(prefill.time == nil)
        #expect(router.surfaces == [.entry(.insulin)])
    }
}
