import Dosing
import Foundation
@testable import Medata
import Navigation
import Records
import Testing
import Tokens

/// What the amount form asks a dose for, and what a tap in the working carries (dosing 2.2, 6.3, 7.12).
@MainActor
struct SuggestedDoseTests {
    private let fixture: EntryFixture

    init() throws {
        fixture = try EntryFixture()
    }

    private func form(editing event: Event? = nil) throws -> EntryFormModel<CarbohydrateAmount> {
        let configuration = try event.map { try #require(EntryConfiguration(editing: .event($0))) } ?? EntryConfiguration(mode: .carbohydrate)
        return EntryFormModel(configuration: configuration, services: fixture.services)
    }

    // MARK: The subject and the reference (2.2, section 1)

    @Test func aNewEntrysSubjectIsWhatTheFormShowsInTheDevicesZone() throws {
        let model = try form()
        #expect(model.subject.time == LocalInstant(EntryFixture.start, in: .current))
        #expect(model.subject.grams == nil)

        model.fields.carbs.type(keys: "62")
        model.pick(EntryFixture.start - 3600)

        #expect(model.subject.time == LocalInstant(EntryFixture.start - 3600, in: .current))
        #expect(model.subject.grams == 62)
    }

    /// A record keeps the offset stored on it wherever the phone is, and is left out of what it is
    /// added to by its identity.
    @Test func anEditedIntakesSubjectKeepsItsIdentityAndItsStoredOffset() throws {
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let log = EventLog(storage: fixture.storage) { kolkata }
        let event = try fixture.storage.database.write { db in
            try log.insert(EventDraft(type: .intake, time: EntryFixture.start - 7200, value: 30, mark: "manual"), in: db)
        }
        let model = try form(editing: event)

        #expect(model.subject == Subject(id: event.id, time: LocalInstant(event.time, utcOffsetMinutes: 330), grams: 30))
    }

    @Test func aNewEntryIsForThePresentAndAnEditForTheRecordsOwnTime() async throws {
        let event = try fixture.insert(EventDraft(type: .intake, time: EntryFixture.start, value: 30, mark: "manual"))

        let edited = try await working(of: fixture.services.suggestedDose(editing: .event(event)), for: form(editing: event).subject)
        let new = try await working(of: fixture.services.suggestedDose(editing: nil), for: Subject(id: nil, time: edited.reference, grams: 30))

        #expect(edited.reference == LocalInstant(of: event))
        #expect(abs(new.reference.instant.timeIntervalSinceNow) < 60)
    }

    /// The intake reaches the dose's records before the sheet has closed, and is the subject there
    /// too, not a second meal to dose for.
    @Test func savingTheEntryDoesNotCountItTwice() async throws {
        fixture.clock.now = .now
        let model = try form()
        model.fields.carbs.type(keys: "60")
        let dose = fixture.services.suggestedDose(editing: nil)
        let before = try await working(of: dose, for: model.subject) {
            let stored = try await model.save()
            // One more record, so the dose has read past the one saved.
            let later = try fixture.insert(EventDraft(type: .insulin, time: .now, value: 1, kind: "bolus", mark: "manual"))
            for _ in 0..<500 where dose.working?.remaining.items.map(\.id) != [later.id] {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(stored == .event(try #require(try fixture.events(.intake).first)))
            #expect(try fixture.events(.intake).map(\.id) == [model.subject.id])
        }

        #expect(before.uncovered.items.isEmpty)
        #expect(dose.working?.remaining.items.count == 1)
        #expect(dose.working?.coverage == before.coverage)
        #expect(dose.working?.uncovered.items.isEmpty == true)
    }

    // MARK: The prefill (7.12)

    @Test func aNoBolusLineCarriesItsMealAndOpensTheInsulinMode() {
        let (prefill, router) = (EntryPrefill(), AppRouter())
        let meal = UUID()

        prefill.open(.unbolused(subject: meal, time: EntryFixture.start), through: router)

        #expect(prefill.insulin == .unbolused(subject: meal, time: EntryFixture.start))
        #expect(prefill.time == nil)
        #expect(router.surfaces == [.entry(.insulin)])
    }

    // MARK: The tier (6.3, 7.7)

    @Test func eachTierHasItsNameAndItsToken() {
        #expect(ConfidenceTier.allCases.map(\.rawValue) == ["High", "Moderate", "Low", "Very low"])
        #expect(ConfidenceTier.allCases.map(\.tint) == [.confidenceHigh, .confidenceModerate, .confidenceLow, .confidenceVeryLow])
    }

    // MARK: Helpers

    /// The dose a model gives for a subject once it has read the records.
    /// `then` runs while the model still follows them.
    private func working(of model: SuggestedDoseModel, for subject: Subject, then: () async throws -> Void = {}) async throws -> DoseWorking {
        model.subject = subject
        let observing = Task { await model.observe() }
        defer { observing.cancel() }
        for _ in 0..<500 where model.working == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let working = try #require(model.working)
        try await then()
        return working
    }
}
