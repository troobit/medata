import FoodLookup
import Foundation
@testable import Medata
import Records
import Testing
import Voice

/// A lookup that answers by the food's words, says nothing for any other, and remembers what it was asked.
actor NamedLookup: FoodLookingUp {
    private let answers: [String: FoodAnswer]
    private(set) var asked: [String] = []
    private var held: [CheckedContinuation<Void, Never>]?

    /// `holding` keeps every answer back until `release`.
    init(_ answers: [String: FoodAnswer], holding: Bool = false) {
        self.answers = answers
        held = holding ? [] : nil
    }

    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        asked += questions.map(\.food)
        if held != nil {
            await withCheckedContinuation { held?.append($0) }
        }
        return questions.map { answers[$0.food] ?? .none }
    }

    func release() {
        held?.forEach { $0.resume() }
        held = nil
    }
}

/// The model behind the entry sheet's microphone (voice 6.2, 6.4, 6.5).
@MainActor
final class SpokenEntryModelTests {
    private let suite = "SpokenEntryModelTests-\(UUID())"
    private let transcriber = SaidTranscriber()
    private let clock = MovedClock()

    private static let table = FoodSource(kind: .table, name: "CoFID 2021")

    /// 47.5 g of carbohydrate in 100 g, and a usual serving of 100 g.
    private static func food(_ name: String, per100 carbohydrate: Double = 47.5) -> FoodMatch {
        FoodMatch(
            food: name, figure: .per100Grams(carbohydrate), protein: .per100Grams(6.3), fat: .per100Grams(20.1), source: table,
            amount: MatchedAmount(grams: 100, isStated: false, source: table)
        )
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func model(_ lookup: NamedLookup = NamedLookup([:])) throws -> SpokenEntryModel {
        let defaults = try #require(UserDefaults(suiteName: suite))
        let resolver = VoiceResolver(
            lookup: lookup, presets: Presets(defaults: defaults), settings: VoiceSettings.Store(defaults: defaults),
            now: { EntryFixture.start }, zone: { .gmt }
        )
        return SpokenEntryModel(dictation: Dictation(transcriber: transcriber, clock: clock), parser: SentenceParser(), resolver: resolver)
    }

    /// Says the sentence, and stops listening once it is heard.
    private func understood(_ sentence: String, by model: SpokenEntryModel) async throws -> [SpokenEntryModel.Item] {
        model.toggle()
        transcriber.say(sentence)
        try await wait(for: "the sentence") { model.state == .listening(heard: sentence) }
        model.toggle()
        try await wait(for: "the records") { model.items != nil }
        #expect(model.state == .understood(heard: sentence, items: model.items ?? []))
        return model.items ?? []
    }

    @Test func aSecondToggleMovesThroughResolvingToUnderstood() async throws {
        let lookup = NamedLookup(["muffin": .match(Self.food("Muffin"))], holding: true)
        let model = try model(lookup)
        #expect(model.state == .idle)
        model.toggle()
        #expect(model.state == .listening(heard: ""))
        transcriber.say("a muffin")
        try await wait(for: "the words") { model.state == .listening(heard: "a muffin") }

        model.toggle()
        try await wait(for: "the lookup to be asked") { model.state == .resolving(heard: "a muffin") }
        await lookup.release()
        try await wait(for: "the record") { model.items != nil }
        let item = try #require(model.items?.first)
        #expect(model.items?.count == 1)
        #expect(item.words == "a muffin")
        #expect(item.request == .food(phrase: "a muffin", place: nil, time: nil))
        guard case .complete(.intake(let intake)) = item.resolution else {
            Issue.record("not an intake: \(String(describing: item.resolution))")
            return
        }
        #expect(intake.carbs == 48)
        #expect(intake.match == Self.food("Muffin"))
    }

    @Test func theTwoSecondPauseEndsListening() async throws {
        let model = try model()
        model.toggle()
        transcriber.say("4 units bolus")
        try await wait(for: "the pause to begin") { clock.sleeping == 1 }
        clock.advance(by: .milliseconds(1900))
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.state == .listening(heard: "4 units bolus"))

        clock.advance(by: .milliseconds(100))
        try await wait(for: "the record") { model.items != nil }
        let item = try #require(model.items?.first)
        #expect(item.words == "4 units bolus")
        #expect(item.resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    @Test func piecesHeardAreJoinedIntoOneSentence() async throws {
        let model = try model()
        model.toggle()
        transcriber.say("4 units")
        transcriber.say("basal")
        try await wait(for: "both pieces") { model.state == .listening(heard: "4 units basal") }
        model.toggle()
        try await wait(for: "the record") { model.items != nil }
        #expect(model.items?.map(\.resolution) == [.complete(.dose(units: 4, kind: .basal, time: nil))])
    }

    @Test func oneSentenceGivesARecordForEachPartInTheOrderSaid() async throws {
        let model = try model(NamedLookup(["muffin": .match(Self.food("Muffin"))]))
        let items = try await understood("a muffin and 4 units bolus", by: model)
        #expect(items.map(\.words) == ["a muffin", "4 units bolus"])
        #expect(items.last?.resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
        guard case .complete(.intake(let intake)) = items.first?.resolution else {
            Issue.record("not an intake")
            return
        }
        #expect(intake.spoken == "a muffin")
        #expect(Set(items.map(\.id)).count == 2)
    }

    /// The units and kind are those said (1.4): a dose is never filled in from anything else.
    @Test func aDoseWithNoKindNeedsItAndAFractionOfAUnitNeedsItsUnits() async throws {
        let model = try model()
        let items = try await understood("4 units and four and a half units basal and 70 units bolus", by: model)
        #expect(items.map(\.resolution) == [.needs(.kind), .needs(.units), .needs(.units)])
        #expect(items.map(\.request) == [
            .dose(units: 4, kind: nil, time: nil), .dose(units: nil, kind: .basal, time: nil), .dose(units: nil, kind: .bolus, time: nil),
        ])
    }

    /// The switch gives the kind of a dose with none said, also where its units are still wanted (1.5).
    @Test func aDoseThatLacksItsUnitsHasTheSwitchsKindOrTheOneSaid() async throws {
        let model = try model()
        VoiceSettings.Store(defaults: try #require(UserDefaults(suiteName: suite))).write(VoiceSettings(bolusWhenNoKind: true))
        let items = try await understood("70 units and four and a half units basal", by: model)
        #expect(items.map(\.resolution) == [.needs(.units), .needs(.units)])
        #expect(items.map(\.request) == [.dose(units: nil, kind: .bolus, time: nil), .dose(units: nil, kind: .basal, time: nil)])
    }

    @Test func wordsThatAreNoRequestGiveAnItemWithNoRequest() async throws {
        let model = try model()
        let items = try await understood("12 and 6.4 glucose", by: model)
        #expect(items.count == 2)
        #expect(items.first?.words == "12")
        #expect(items.first?.request == nil)
        #expect(items.first?.resolution == nil)
        #expect(items.last?.resolution == .complete(.glucose(value: 6.4, time: nil)))
    }

    @Test func chooseResolvesAnItemAgainWithTheChoice() async throws {
        let (blueberry, plain) = (Self.food("Blueberry muffin", per100: 52), Self.food("Muffin"))
        let lookup = NamedLookup(["muffin": .choice([blueberry, plain])])
        let model = try model(lookup)
        let items = try await understood("a muffin and 4 units bolus", by: model)
        let item = try #require(items.first)
        #expect(item.resolution == .needs(.whichFood([blueberry, plain])))

        await model.choose(.food(plain), for: item.id)
        let chosen = try #require(model.items?.first)
        #expect(chosen.id == item.id)
        guard case .complete(.intake(let intake)) = chosen.resolution else {
            Issue.record("not an intake")
            return
        }
        #expect(intake.match == plain)
        #expect(intake.carbs == 48)
        // The other record is as it was, and the lookup was asked once.
        #expect(model.items?.last == items.last)
        #expect(await lookup.asked == ["muffin"])
    }

    @Test func twoFoodsSaidTogetherAreLookedUpJoinedFirst() async throws {
        let lookup = NamedLookup(["fish and chips": .match(Self.food("Fish and chips"))])
        let model = try model(lookup)
        let items = try await understood("fish and chips", by: model)
        #expect(items.map(\.words) == ["fish and chips"])
        #expect(await lookup.asked == ["fish and chips"])
    }

    @Test func twoFoodsTheLookupHasNotGotTogetherAreLookedUpSingly() async throws {
        let lookup = NamedLookup(["rice": .match(Self.food("Rice", per100: 30))])
        let model = try model(lookup)
        let items = try await understood("rice and zzzz", by: model)
        #expect(await lookup.asked == ["rice and zzzz", "rice", "zzzz"])
        #expect(items.map(\.words) == ["rice", "zzzz"])
        #expect(items.map(\.request) == [.food(phrase: "rice", place: nil, time: nil), .food(phrase: "zzzz", place: nil, time: nil)])
        #expect(items.last?.resolution == .needs(.carbohydrate(food: "zzzz")))
        guard case .complete(.intake(let intake)) = items.first?.resolution else {
            Issue.record("not an intake")
            return
        }
        #expect(intake.carbs == 30)
        #expect(intake.spoken == "rice")
    }

    /// The time is asked for by Siri (4.3); the sheet leaves its time at the present and shows the words.
    @Test func aTimeLaterThanNowIsLeftOutAndItsWordsKept() async throws {
        let model = try model()
        // The clock stands at 08:00.
        let items = try await understood("4 units bolus at 23:00", by: model)
        let item = try #require(items.first)
        #expect(item.resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
        #expect(item.timeNotTaken == "at 23:00")
        #expect(item.time == nil)
    }

    @Test func aTimeSaidIsTheItemsTime() async throws {
        let model = try model()
        let items = try await understood("4 units bolus 20 minutes ago", by: model)
        #expect(items.first?.time == EntryFixture.start - 1200)
        #expect(items.first?.timeNotTaken == nil)
    }

    /// A dose whose kind is still to be chosen keeps the time said, so it is not stored at the present.
    @Test func aRecordThatLacksAValueKeepsTheTimeSaid() async throws {
        let model = try model(NamedLookup(["muffin": .choice([Self.food("Blueberry muffin", per100: 52), Self.food("Muffin")])]))
        let items = try await understood("4 units 20 minutes ago and a muffin at 07:30", by: model)
        #expect(items.map(\.resolution).first == .needs(.kind))
        #expect(items.first?.time == EntryFixture.start - 1200)
        #expect(items.last?.time == EntryFixture.start - 1800)
        // Chosen, it is still at the time said.
        let muffin = try #require(items.last)
        await model.choose(.food(Self.food("Muffin")), for: muffin.id)
        #expect(model.items?.last?.time == EntryFixture.start - 1800)
    }

    @Test func nothingHeardIsNothingUnderstood() async throws {
        let model = try model()
        model.toggle()
        try await wait(for: "the microphone") { model.dictation.state == .listening }
        model.toggle()
        try await wait(for: "listening to end") { model.state == .idle }
        #expect(model.items == nil)
    }

    @Test func clearForgetsWhatWasUnderstood() async throws {
        let model = try model()
        _ = try await understood("4 units bolus", by: model)
        model.clear()
        #expect(model.state == .idle)
    }
}
