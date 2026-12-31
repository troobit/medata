import AppIntents
import Foundation
@testable import Medata
import Navigation
import Records
import SwiftUI
import Testing
import Training
import Voice

/// The card Siri shows of a spoken record, and its three buttons (voice 5.1, 9.1). The system runs the intents;
/// each one's work is its `run`, called here over a database of the test's own.
@MainActor
final class CardIntentTests {
    private let fixture: EntryFixture
    private let suite = "CardIntentTests-\(UUID())"
    private let router = AppRouter()
    private let prefill = EntryPrefill()
    private let voice: VoiceServices

    init() throws {
        let fixture = try EntryFixture()
        self.fixture = fixture
        let defaults = try #require(UserDefaults(suiteName: suite))
        let clock = fixture.clock
        let settings = VoiceSettings.Store(defaults: defaults)
        let data = VoiceData(
            settings: settings, journal: VoiceJournal(defaults: defaults),
            resolver: VoiceResolver(lookup: nil, presets: fixture.presets, settings: settings, now: { clock.now })
        )
        let source = VoiceServices.Source(
            entry: fixture.services, deletion: fixture.deletion, voice: data,
            kept: SpokenRequestStore(storage: fixture.storage, developerMode: { false })
        )
        voice = VoiceServices(router: router, prefill: prefill) { source }
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func recorded(_ understood: Understood) async throws -> Recorded {
        try await voice.record(understood, heard: Heard(route: .siri, received: [:]))
    }

    private func intake(carbs: Int, name: String?) -> Understood {
        .intake(SpokenIntake(carbs: carbs, name: name, mark: HandEntry.manual, time: nil))
    }

    // MARK: Where the intents appear

    private struct Metadata: Decodable {
        var actions: [String: Action]
        struct Action: Decodable {
            var isDiscoverable: Bool
            var systemProtocols: [String]
            var supportedModes: Int
        }
    }

    @Test(arguments: ["RecordCardIntent", "UndoRecordIntent", "AdjustRecordIntent", "SaveRecordAsQuickAddIntent"])
    func theCardsIntentsAreNotDiscoverableAndNotTools(_ name: String) throws {
        let file = try #require(Bundle.main.url(forResource: "extract", withExtension: "actionsdata", subdirectory: "Metadata.appintents"))
        let action = try #require(try JSONDecoder().decode(Metadata.self, from: Data(contentsOf: file)).actions[name])
        #expect(!action.isDiscoverable)
        #expect(!action.systemProtocols.contains { $0.contains("ToolIntent") })
    }

    @Test func adjustOpensTheAppAndTheOthersDoNot() {
        #expect(AdjustRecordIntent.supportedModes == .foreground)
        #expect(UndoRecordIntent.supportedModes != .foreground)
        #expect(SaveRecordAsQuickAddIntent.supportedModes != .foreground)
    }

    // MARK: A record's reference as an intent holds it

    @Test func aReferenceComesBackFromItsText() {
        let event = RecordRef.event(UUID())
        #expect(RecordRef(text: event.text) == event)
        #expect(RecordRef(text: RecordRef.reading(42).text) == .reading(42))
        #expect(RecordRef.reading(42).text == "reading:42")
        for text in ["", "event", "event:", "event:42", "reading:x", "meal:42", "reading:1:2"] {
            #expect(RecordRef(text: text) == nil, "\(text)")
        }
    }

    // MARK: The card

    @Test func theCardOfADoseShowsItsLineUndoAndAdjust() async throws {
        let dose = try await recorded(.dose(units: 4, kind: .bolus, time: nil))
        let content = await RecordCard.Content(of: dose.ref, said: nil, through: voice)

        #expect(content == RecordCard.Content(ref: dose.ref, line: "4 units bolus, \(EventText.time(EntryFixture.start))", actions: [.undo, .adjust]))
        #expect(content.line == dose.line)
        #expect(try render(content).height > 0)
    }

    @Test func theCardOfAReadingShowsItsLineUndoAndAdjust() async throws {
        let reading = try await recorded(.glucose(value: 6.4, time: nil))
        let content = await RecordCard.Content(of: reading.ref, said: nil, through: voice)

        #expect(content.line == "6.4 mmol/L, \(EventText.time(EntryFixture.start))")
        #expect(content.actions == [.undo, .adjust])
    }

    @Test func theCardOfAnIntakeAlsoSavesItAsAQuickAdd() async throws {
        let muffin = try await recorded(intake(carbs: 48, name: "Muffin"))
        let content = await RecordCard.Content(of: muffin.ref, said: "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021", through: voice)

        #expect(content.actions == [.undo, .adjust, .saveQuickAdd])
        #expect(content.line == "Muffin, 100 g (usual serving): 48 g carbohydrate, CoFID 2021", "the line said as it was written")
        #expect(RecordCard.Content.Action.allTitles == ["Undo", "Adjust", "Save as quick-add"])
        #expect(try render(content).height > 0)
    }

    @Test func theCardOfARecordThatIsGoneSaysRemovedAndOffersNothing() async throws {
        let content = await RecordCard.Content(of: .event(UUID()), said: "4 units bolus, 14:05", through: voice)

        #expect(content == .removed)
        #expect(content.line == nil)
        #expect(RecordCard.removed == "Removed")
        #expect(try render(content).height > 0)
        #expect(await RecordCard.Content(of: nil, said: nil, through: voice) == .removed)
    }

    /// The view draws, as the system draws it outside the app with no environment of the app's.
    private func render(_ content: RecordCard.Content) throws -> CGSize {
        let renderer = ImageRenderer(content: RecordCard(content: content).frame(width: 340))
        let image = try #require(renderer.cgImage)
        return CGSize(width: image.width, height: image.height)
    }

    // MARK: Undo

    @Test func undoRemovesThatRecordAndTheCardThenSaysRemoved() async throws {
        let first = try await recorded(.dose(units: 4, kind: .bolus, time: nil))
        let second = try await recorded(.dose(units: 12, kind: .basal, time: nil))

        #expect(await UndoRecordIntent.run(first.ref, through: voice))

        #expect(try fixture.events(.insulin).map(\.value) == [12], "the record of the card, not the last one written")
        #expect(await RecordCard.Content(of: first.ref, said: first.line, through: voice) == .removed)
        #expect(await RecordCard.Content(of: second.ref, said: second.line, through: voice).line == second.line)
        #expect(await UndoRecordIntent.run(first.ref, through: voice) == false, "a second tap removes nothing")
        #expect(try fixture.events(.insulin).count == 1)
    }

    // MARK: Save as quick-add

    @Test func saveAsQuickAddSavesUnderTheRecordsName() async throws {
        let muffin = try await recorded(intake(carbs: 48, name: "Muffin"))
        _ = try await recorded(intake(carbs: 30, name: "Toast"))

        #expect(await SaveRecordAsQuickAddIntent.run(muffin.ref, name: nil, through: voice) == .said("Saved: Muffin, 48 g carbohydrate"))
        #expect(fixture.presets.all().contains { $0.name == "Muffin" && $0.carbs == 48 })
        #expect(!fixture.presets.all().contains { $0.name == "Toast" })
    }

    @Test func saveAsQuickAddReportsTheNameMissingWhereTheRecordHasNone() async throws {
        let before = fixture.presets.all()
        let unnamed = try await recorded(intake(carbs: 40, name: nil))

        #expect(await SaveRecordAsQuickAddIntent.run(unnamed.ref, name: nil, through: voice) == .needsName)
        #expect(fixture.presets.all() == before)
        #expect(await SaveRecordAsQuickAddIntent.run(unnamed.ref, name: "Porridge", through: voice) == .said("Saved: Porridge, 40 g carbohydrate"))
    }

    @Test func saveAsQuickAddOfADoseSavesNothing() async throws {
        let before = fixture.presets.all()
        let dose = try await recorded(.dose(units: 4, kind: .bolus, time: nil))

        #expect(await SaveRecordAsQuickAddIntent.run(dose.ref, name: "Bolus", through: voice) == .said("There is no meal or intake to save."))
        #expect(fixture.presets.all() == before)
    }

    // MARK: Adjust

    @Test func adjustGivesTheRecordToThePrefillAndSelectsRecords() async throws {
        let dose = try await recorded(.dose(units: 4, kind: .bolus, time: nil))
        #expect(router.tab == .home)

        AdjustRecordIntent.run(dose.ref, through: voice)

        #expect(router.tab == .records)
        #expect(router.surfaces.isEmpty, "the Records page presents its own editor")
        #expect(prefill.edit == dose.ref)
        #expect(prefill.takeEdit() == dose.ref)
        #expect(prefill.takeEdit() == nil, "it is taken once")
        #expect(try fixture.events(.insulin).count == 1, "nothing is written")
    }
}

private extension RecordCard.Content.Action {
    static let allTitles = [undo, adjust, saveQuickAdd].map(RecordCard.title)
}
