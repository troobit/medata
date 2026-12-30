import AppIntents
import FoodLookup
import Foundation
@testable import Medata
import Navigation
import Records
import SwiftUI
import Testing
import Vision
import Voice

/// The card Siri shows and what its buttons do (voice 5.1, 9.1).
@MainActor
struct CardIntentTests {
    private let fixture: EntryFixture
    private var now: String { EventText.time(EntryFixture.start) }

    init() throws { fixture = try EntryFixture() }

    @discardableResult
    private func record(_ understood: Understood) async throws -> RecordRef {
        try await fixture.voice().record(understood, heard: Heard(route: .siri, received: [:])).ref
    }

    @Test func theCardsIntentsAreOfferedNowhereElse() throws {
        let extracted = try ExtractedIntents()
        for name in ["RecordCardIntent", "UndoRecordIntent", "AdjustRecordIntent", "SaveRecordAsQuickAddIntent"] {
            let action = try #require(extracted.actions[name])
            #expect(!action.isDiscoverable && !action.isTool, "\(name)")
        }
        #expect(AdjustRecordIntent.supportedModes == .foreground)
        #expect(UndoRecordIntent.supportedModes == .background)
    }

    @Test func aRecordsTextLeadsBackToIt() {
        for ref in [.event(UUID()), .reading(12)] as [RecordRef] {
            #expect(RecordRef(text: ref.text) == ref)
        }
        #expect(RecordRef(text: "") == nil && RecordRef(text: "4 units") == nil)
    }

    // MARK: What the card shows

    @Test func aDoseAndAReadingShowTheirLinesAndNoQuickAdd() async throws {
        let voice = fixture.voice()
        let dose = try #require(try await voice.card(try await record(.dose(units: 4, kind: .bolus, time: nil))))
        #expect(dose.line == "4 units bolus, \(now)" && dose.name == nil && !dose.offersQuickAdd)
        let reading = try #require(try await voice.card(try await record(.glucose(value: 6.4, time: nil))))
        #expect(reading.line == "6.4 mmol/L, \(now)" && !reading.offersQuickAdd)
    }

    @Test func aFoodShowsItsNameAndAQuickAddIsNotOfferedAgain() async throws {
        let voice = fixture.voice()
        let food = try await record(.intake(SpokenIntake(carbs: 48, name: "Muffin", spoken: "a muffin")))
        let card = try #require(try await voice.card(food))
        #expect(card.name == "Muffin" && card.line == "48 g carbohydrate, \(now)" && card.offersQuickAdd)

        let pint = try await record(.intake(SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint")))
        let quickAdd = try #require(try await voice.card(pint))
        #expect(quickAdd.name == nil && quickAdd.line == "A pint: 17 g carbohydrate, quick add" && !quickAdd.offersQuickAdd)
    }

    /// The card is drawn again after a button, and shows what is stored by then.
    @Test func theCardFollowsAnEdit() async throws {
        let ref = try await record(.dose(units: 4, kind: .bolus, time: nil))
        var dose = try #require(try fixture.events(.insulin).first)
        dose.value = 5
        let (log, edited) = (fixture.log, dose)
        try await fixture.storage.database.write { try log.update(edited, in: $0) }
        #expect(try await fixture.voice().card(ref)?.line == "5 units bolus, \(now)")
    }

    // MARK: The buttons

    @Test func undoRemovesThatRecordAndTheCardSaysSo() async throws {
        let voice = fixture.voice()
        let dose = try await record(.dose(units: 4, kind: .bolus, time: nil))
        try await record(.dose(units: 12, kind: .basal, time: nil))
        try await UndoRecordIntent.run(dose.text, through: voice)
        #expect(try fixture.events(.insulin).map(\.value) == [12])
        #expect(try await voice.card(dose) == nil)
        try await UndoRecordIntent.run(dose.text, through: voice)
        try await UndoRecordIntent.run("", through: voice)
        #expect(try fixture.events(.insulin).map(\.value) == [12], "a second tap removes nothing else")
    }

    @Test func aRecordIsSavedAsAQuickAddUnderItsNameOnce() async throws {
        let voice = fixture.voice()
        let food = try await record(.intake(SpokenIntake(carbs: 48, protein: 6, name: "Muffin", spoken: "a muffin")))
        #expect(await SaveRecordAsQuickAddIntent.run(food.text, name: nil, through: voice) == .said("Saved: Muffin, 48 g carbohydrate"))
        #expect(fixture.presets.all().contains { $0.name == "Muffin" && $0.carbs == 48 && $0.protein == 6 })
        #expect(try await voice.card(food)?.offersQuickAdd == false)
    }

    @Test func aRecordWithNoNameIsAskedForOne() async throws {
        let voice = fixture.voice()
        let before = fixture.presets.all()
        try await record(.intake(SpokenIntake(carbs: 48, name: "Muffin", spoken: "a muffin")))
        let stated = try await record(.intake(SpokenIntake(carbs: 40)))
        #expect(await SaveRecordAsQuickAddIntent.run(stated.text, name: nil, through: voice) == .needsName)
        #expect(await SaveRecordAsQuickAddIntent.run("", name: nil, through: voice) == .said("Nothing was saved."), "not the last meal in its place")
        #expect(fixture.presets.all() == before)
        #expect(await SaveRecordAsQuickAddIntent.run(stated.text, name: "Toast", through: voice) == .said("Saved: Toast, 40 g carbohydrate"))
    }

    @Test func adjustHandsTheRecordToRecords() {
        let (prefill, router) = (EntryPrefill(), AppRouter())
        let ref = RecordRef.event(UUID())
        AdjustRecordIntent.run(ref.text, prefill: prefill, router: router)
        #expect(prefill.edit == ref && router.tab == .records)
        #expect(prefill.take() == nil, "the entry sheet takes nothing of it")
        #expect(prefill.edit == ref)
    }

    @Test func adjustWaitsForWorkOnAnOpenSheet() {
        let (prefill, router) = (EntryPrefill(), AppRouter())
        router.open(.entry(.insulin))
        router.setHoldsWork(true, for: .entry(.insulin))
        AdjustRecordIntent.run(RecordRef.reading(3).text, prefill: prefill, router: router)
        #expect(router.surfaces == [.entry(.insulin)] && router.tab == .home)
        router.didDismiss(.entry(.insulin))
        #expect(router.surfaces.isEmpty && router.tab == .records)
    }

    // MARK: The view

    /// The words the card draws.
    private func words(_ content: RecordCard.Content?) throws -> String {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try image(content)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func image(_ content: RecordCard.Content?) throws -> CGImage {
        let renderer = ImageRenderer(content: RecordCard(content: content).frame(width: 340).environment(\.colorScheme, .dark))
        renderer.scale = 2
        return try #require(renderer.cgImage)
    }

    @Test func theCardHasItsLineAndButtons() async throws {
        let voice = fixture.voice()
        let dose = try await voice.card(try await record(.dose(units: 4, kind: .bolus, time: nil)))
        let food = try await voice.card(try await record(.intake(SpokenIntake(carbs: 48, name: "Muffin", spoken: "a muffin"))))
        let shown = try words(dose)
        #expect(["4 units bolus", "Undo", "Adjust"].allSatisfy(shown.contains), "\(shown)")
        #expect(!shown.contains("quick-add"))
        let shownFood = try words(food)
        #expect(["Muffin", "48 g carbohydrate", "Undo", "Adjust", "Save as quick-add"].allSatisfy(shownFood.contains), "\(shownFood)")
        #expect(try words(nil) == "Removed")
        for (name, content) in [("dose", dose), ("food", food), ("removed", nil)] {
            let drawn = UIImage(cgImage: try image(content))
            Attachment.record(try #require(drawn.pngData()), named: "card-\(name).png")
        }
    }
}
