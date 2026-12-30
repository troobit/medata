import FoodLookup
import Foundation
@testable import Medata
import Records
import Synchronization
import Testing
import Voice

/// Gives each food its own answer, and `none` for one it has not.
nonisolated final class TableLookup: FoodLookingUp {
    private let answers: [String: FoodAnswer]
    private let asked = Mutex<[String]>([])
    var foods: [String] { asked.withLock { $0 } }

    init(_ answers: [String: FoodAnswer]) { self.answers = answers }

    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        asked.withLock { $0 += questions.map(\.food) }
        return questions.map { answers[$0.food] ?? .none }
    }
}

extension FoodMatch {
    /// From CoFID 2021, for one usual serving of `grams`.
    nonisolated static func table(_ food: String, per100: Double, protein: Double? = nil, fat: Double? = nil, grams: Double?) -> FoodMatch {
        let source = FoodSource(kind: .table, name: "CoFID 2021")
        return FoodMatch(
            food: food, figure: .per100Grams(per100), protein: protein.map { .per100Grams($0) }, fat: fat.map { .per100Grams($0) },
            source: source, amount: grams.map { MatchedAmount(grams: $0, isStated: false, source: source) }
        )
    }
}

/// A sentence from the microphone to what the sheet opens on (voice 6.2, 6.4, 6.5, 9.3). It is 08:00 UTC on 2027-01-15.
@MainActor
struct SpokenEntryModelTests {
    private let fixture: EntryFixture
    private let clock = MovedClock()
    private let transcriber = DrivenTranscriber()
    private let muffin = FoodMatch.table("Muffin", per100: 48, protein: 6, fat: 13, grams: 100)

    init() throws { fixture = try EntryFixture() }

    private func model(_ answers: [String: FoodAnswer] = [:], left: @escaping (SpokenEntryModel.Item) -> Void = { _ in }) -> SpokenEntryModel {
        model(TableLookup(answers), left: left)
    }

    private func model(_ lookup: TableLookup, left: @escaping (SpokenEntryModel.Item) -> Void = { _ in }) -> SpokenEntryModel {
        SpokenEntryModel(
            dictation: Dictation(transcriber: transcriber, sleep: clock.sleep), resolver: fixture.resolver(lookup: lookup), left: left
        )
    }

    /// Says the words and stops with a second tap.
    private func say(_ words: String, to model: SpokenEntryModel) async throws {
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear(words)
        try await eventually("the words") { model.state == .listening(heard: words) }
        model.toggle()
        try await eventually("an answer") { if case .understood = model.state { true } else { false } }
    }

    @Test func aTapListensAndASecondUnderstands() async throws {
        let model = model()
        #expect(model.state == .idle)
        model.toggle()
        #expect(model.state == .listening(heard: ""))
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear("4 units")
        await transcriber.hear("bolus")
        try await eventually("the words") { model.state == .listening(heard: "4 units bolus") }
        #expect(model.items.isEmpty)
        model.toggle()
        try await eventually("an answer") { model.items.count == 1 }
        let item = try #require(model.items.first)
        #expect(item.words == "4 units bolus")
        #expect(item.sentence == "4 units bolus")
        #expect(item.resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
        #expect(item.mode == .insulin)
        #expect(item.time == nil && item.unreadTime == nil)
        #expect(try fixture.events(.insulin).isEmpty, "nothing is written")
    }

    /// A launcher opens its destination twice, and the second must not stop what the first started (10.3).
    @Test func listeningAskedForTwiceGoesOn() async throws {
        let model = model()
        model.listen()
        model.listen()
        try await eventually("the microphone") { model.dictation.state == .listening }
        model.listen()
        await transcriber.hear("4 units bolus")
        try await eventually("the words") { model.state == .listening(heard: "4 units bolus") }
        model.toggle()
        try await eventually("an answer") { model.items.count == 1 }
    }

    @Test func thePauseEndsTheSentence() async throws {
        let model = model()
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear("glucose 6.4")
        try await eventually("the pause") { clock.sleeping == 1 }
        clock.advance(by: .seconds(1.9))
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.state == .listening(heard: "glucose 6.4"))
        clock.advance(by: .seconds(0.2))
        try await eventually("an answer") { model.items.map(\.resolution) == [.complete(.glucose(value: 6.4, time: nil))] }
    }

    @Test func aSentenceIsResolvedBeforeItIsShown() async throws {
        let (asked, answered) = (AsyncStream.makeStream(of: Void.self), AsyncStream.makeStream(of: Void.self))
        let lookup = HeldLookup(answer: .match(muffin), asked: asked.continuation, release: answered.stream)
        let model = SpokenEntryModel(dictation: Dictation(transcriber: transcriber, sleep: clock.sleep), resolver: fixture.resolver(lookup: lookup))
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear("a muffin")
        try await eventually("the words") { model.state == .listening(heard: "a muffin") }
        model.toggle()
        for await _ in asked.stream { break }
        #expect(model.state == .resolving(heard: "a muffin"))
        model.toggle()
        #expect(model.state == .resolving(heard: "a muffin"), "a tap meanwhile starts nothing")
        answered.continuation.finish()
        try await eventually("an answer") { model.items.count == 1 }
    }

    @Test func oneSentenceGivesARecordForEach() async throws {
        let model = model(["muffin": .match(muffin)])
        try await say("a muffin and 4 units bolus", to: model)
        #expect(model.items.map(\.words) == ["a muffin", "4 units bolus"])
        #expect(model.items.map(\.mode) == [.carbohydrate, .insulin])
        #expect(model.items[0].intake?.carbs == 48)
        #expect(model.items[1].resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    @Test func wordsThatAreNoRequestAreKeptAsWords() async throws {
        var left = 0
        let model = model { _ in left += 1 }
        try await say("undo that", to: model)
        let item = try #require(model.items.first)
        #expect(item.words == "undo that")
        #expect(item.request == nil && item.resolution == nil && item.mode == nil)
        model.clear()
        #expect(left == 0)
    }

    // MARK: Doses

    @Test func aKindNotSaidIsMissingAndOneTheSwitchGivesIsNot() async throws {
        let model = model()
        try await say("4 units", to: model)
        #expect(model.items.map(\.request) == [.dose(units: 4, kind: nil, time: nil)])
        #expect(model.items.map(\.resolution) == [.needs(.kind)])
        fixture.voiceSettings.write(VoiceSettings(bolusWhenNoKind: true))
        try await say("4 units", to: model)
        #expect(model.items.map(\.request) == [.dose(units: 4, kind: .bolus, time: nil)])
        // The units are asked for first. The kind is still the switch's.
        try await say("four and a half units", to: model)
        #expect(model.items.map(\.request) == [.dose(units: nil, kind: .bolus, time: nil)])
        #expect(model.items.map(\.resolution) == [.needs(.units)])
        try await say("4 units basal", to: model)
        #expect(model.items.map(\.request) == [.dose(units: 4, kind: .basal, time: nil)])
    }

    @Test func aTimeIsReadOnceAndOneNotUnderstoodHidesNothing() async throws {
        let model = model(["muffin": .choice([muffin, .table("Blueberry muffin", per100: 60, grams: 110)])])
        try await say("a muffin twenty minutes ago", to: model)
        var item = try #require(model.items.first)
        #expect(item.time == EntryFixture.start - 1200)
        fixture.clock.now += 300
        await model.choose(.food(muffin), for: item.id)
        #expect(model.items.first?.time == EntryFixture.start - 1200, "five minutes on the sheet do not move it")

        try await say("4 units basal yesterday", to: model)
        item = try #require(model.items.first)
        #expect(item.unreadTime == "yesterday")
        #expect(item.time == nil)
        #expect(item.resolution == .complete(.dose(units: 4, kind: .basal, time: nil)))
    }

    // MARK: Foods

    @Test func neighbouringFoodsAreLookedUpWholeAndThenSingly() async throws {
        let whole = TableLookup(["fish and chips": .match(.table("Fish and chips", per100: 20, grams: 300))])
        let first = model(whole)
        try await say("fish and chips", to: first)
        #expect(whole.foods == ["fish and chips"])
        #expect(first.items.map(\.intake?.carbs) == [60])

        let single = TableLookup(["fish": .match(.table("Cod", per100: 10, grams: 200)), "chips": .none])
        let second = model(single)
        try await say("fish and chips", to: second)
        #expect(single.foods == ["fish and chips", "fish", "chips"])
        #expect(second.items.map(\.words) == ["fish", "chips"])
        #expect(second.items[0].intake?.carbs == 20)
        #expect(second.items[1].resolution == .needs(.carbohydrate(food: "chips")))
        #expect(second.items[1].intake == SpokenIntake(carbs: 0, name: "chips", spoken: "chips"))
    }

    @Test func aChoiceResolvesItsItemAgain() async throws {
        let blueberry = FoodMatch.table("Blueberry muffin", per100: 60, grams: 110), milk = FoodMatch.table("Milk", per100: 5, grams: nil)
        let lookup = TableLookup(["muffin": .choice([muffin, blueberry, milk])])
        let model = model(lookup)
        try await say("a muffin and 4 units bolus", to: model)
        let id = try #require(model.items.first).id
        #expect(model.items[0].question == .whichFood([muffin, blueberry, milk]))
        #expect(model.items[0].chosen == nil)
        #expect(model.items[0].match == nil)

        await model.choose(.food(blueberry), for: id)
        #expect(model.items[0].intake?.carbs == 66)
        #expect(model.items[0].chosen == .food(blueberry))
        // Another amount of it leaves the answer as it was, and another answer can be given.
        await model.choose(.amount(.grams(55), of: blueberry), for: id)
        #expect(model.items[0].intake?.carbs == 33)
        #expect(model.items[0].chosen == .food(blueberry))
        await model.choose(.food(milk), for: id)
        #expect(model.items[0].resolution == .needs(.amount(of: milk)))
        #expect(model.items[0].match == milk)
        #expect(model.items[0].question == .whichFood([muffin, blueberry, milk]))
        await model.choose(.amount(.grams(200), of: milk), for: id)
        #expect(model.items[0].intake?.carbs == 10)

        #expect(model.items[1].resolution == .complete(.dose(units: 4, kind: .bolus, time: nil)))
        #expect(lookup.foods == ["muffin"], "a choice looks nothing up")
    }

    // MARK: What is left

    @Test func hearingNothingLeavesTheSheetAsItWas() async throws {
        let model = model()
        try await say("4 units bolus", to: model)
        let before = model.state
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        model.toggle()
        try await eventually("the sheet as it was") { model.state == before }
    }

    @Test func anItemNotSavedIsLeftOnce() async throws {
        var left: [String] = []
        let model = model { left.append($0.words) }
        try await say("4 units bolus and glucose 6.4", to: model)
        model.didSave(model.items[0].id)
        model.clear()
        #expect(left == ["glucose 6.4"])
        #expect(model.state == .idle)

        try await say("a swim", to: model)
        try await say("a walk", to: model)
        #expect(left == ["glucose 6.4", "a swim"], "the next sentence takes its place")
        model.close()
        model.close()
        #expect(left == ["glucose 6.4", "a swim", "a walk"])
    }

    @Test func closingTheSheetWhileListeningUnderstandsNothing() async throws {
        let model = model()
        model.toggle()
        try await eventually("the microphone") { model.dictation.state == .listening }
        await transcriber.hear("4 units bolus")
        try await eventually("the words") { model.state == .listening(heard: "4 units bolus") }
        model.close()
        try await eventually("the microphone to close") { model.dictation.state == .idle }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.items.isEmpty)
    }
}

/// Answers once released.
private struct HeldLookup: FoodLookingUp {
    let answer: FoodAnswer
    let asked: AsyncStream<Void>.Continuation
    let release: AsyncStream<Void>

    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        asked.yield()
        for await _ in release {}
        return questions.map { _ in answer }
    }
}
