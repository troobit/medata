import Estimation
import Foundation
import GRDB
import Platform
import Records
import Synchronization
import Testing
@testable import FoodLookup

/// The service: which source answers, one answer or several, the limit and the switches (lookup 1 to 4).
struct FoodLookupServiceTests {
    private let store = TestDefaults()
    private let records = TestRecords()
    private let clock = TestClock()
    private let time = Date(timeIntervalSince1970: 1_798_700_000)

    /// Online is on unless a test turns it off, and position off unless it turns it on.
    private func service(
        _ foods: [Food] = [], online: [any OnlineFoodSource] = [], places: (any PlaceFinding)? = nil,
        settings: LookupSettings = LookupSettings(online: true), log: Log = Log(category: "lookup")
    ) -> FoodLookupService {
        store.settings.write(settings)
        return FoodLookupService(
            presets: store.presets, index: FoodIndex(foods), eventLog: records.log, reader: records.storage.database, settings: store.settings,
            online: online, places: places, clock: clock, now: { [time] in time }, log: log
        )
    }

    private static func food(_ name: String, kind: FoodSource.Kind = .publisher, carbohydrate: Double = 30) -> OnlineFood {
        OnlineFood(name: name, source: FoodSource(kind: kind, name: "Maker"), figure: .per100Grams(carbohydrate), servingGrams: 100)
    }

    /// Has the food wherever it is asked.
    private static func source(_ name: String, kind: FoodSource.Kind = .publisher, held: Gate? = nil) -> FakeSource {
        FakeSource(held: held) { _ in [food(name, kind: kind)] }
    }

    /// Has the food only at a place, or only with none.
    private static func source(_ name: String, atPlace: Bool, kind: FoodSource.Kind = .publisher) -> FakeSource {
        FakeSource { ($0.place != nil) == atPlace ? [food(name, kind: kind)] : [] }
    }

    private func names(_ service: FoodLookupService, _ food: String = "pie", at place: String? = nil) async -> [String] {
        await service.answers(to: [FoodQuestion(food: food)], at: place).flatMap { $0.matches.map(\.food) }
    }

    private let pie = Food.test("Pie", usual: 100)

    // MARK: Order (3.1, 3.3, 2.2)

    @Test func aQuickAddComesFirstAndNothingIsAskedOnline() async throws {
        try store.presets.save(Preset(name: "Pie", carbs: 44))
        let online = Self.source("Online"), places = FakePlaces("Tesco")
        let service = service([pie], online: [online], places: places, settings: LookupSettings(online: true, useLocation: true))
        let answers = await service.answers(to: [FoodQuestion(food: "pie")], at: nil)
        #expect(answers.first?.matches.first?.carbohydrate == 44)
        #expect(online.asked.isEmpty)
        #expect(places.count == 0)
    }

    @Test func aPlacesOwnFoodComesBeforeTheDatabase() async {
        #expect(await names(service([pie], online: [Self.source("The pub's pie", atPlace: true)]), at: "The Pub") == ["The pub's pie"])
    }

    @Test func theDatabaseAnswersWhereThePlaceHasNone() async {
        let online = Self.source("Anyone's pie", atPlace: false)
        #expect(await names(service([pie], online: [online]), at: "The Pub") == ["Pie"])
        #expect(online.asked == [.init(words: ["pie"], place: ["The", "Pub"])])
    }

    @Test func anyPublishedFigureComesLast() async {
        #expect(await names(service(online: [Self.source("Anyone's pie", atPlace: false)]), at: "The Pub") == ["Anyone's pie"])
        #expect(await names(service(online: [Self.source("Anyone's pie")])) == ["Anyone's pie"])
    }

    /// The words go as they were said: those `FoodIndex` compares by would search for `py`.
    @Test func aSourceIsGivenTheWordsAsSaid() async {
        let online = FakeSource()
        _ = await names(service(online: [online]), "Shepherd's pie", at: "McDonald's")
        #expect(online.asked.count == 2)
        #expect(online.asked.contains(.init(words: ["Shepherd's", "pie"], place: ["McDonald's"])))
        #expect(online.asked.contains(.init(words: ["Shepherd's", "pie"], place: nil)))
    }

    @Test func theFirstSourceOfTheListAnswersThoughItRepliesLast() async {
        let gate = Gate()
        let first = Self.source("First", held: gate)
        let second = FakeSource { _ in
            gate.open()
            return [Self.food("Second")]
        }
        #expect(await names(service(online: [first, second])) == ["First"])
    }

    @Test func theFirstSourcesAnswerWaitsForNoOther() async {
        let held = Self.source("Second", held: Gate())
        #expect(await names(service(online: [Self.source("First"), held])) == ["First"])
        await held.cancelled.wait()
    }

    @Test func aSourceAddedAtTheEndChangesNoAnswer() async {
        let first = FakeSource { $0.words == ["pie"] ? [Self.food("First")] : [] }
        let questions = [FoodQuestion(food: "pie"), FoodQuestion(food: "cake")]
        let alone = await service(online: [first]).answers(to: questions, at: nil)
        let both = await service(online: [first, Self.source("Second")]).answers(to: questions, at: nil)
        #expect(alone[0] == both[0])
        #expect(alone[1] == .none)
        #expect(both[1].matches.map(\.food) == ["Second"])
    }

    @Test func anEstimateIsGivenOnlyWhereNothingElseHasTheFood() async {
        let estimate = Self.source("Estimate", kind: .estimate)
        #expect(await names(service(online: [estimate]), at: "The Pub") == ["Estimate"])
        #expect(await names(service([pie], online: [estimate]), at: "The Pub") == ["Pie"])
        #expect(await names(service(online: [estimate, Self.source("Published")]), at: "The Pub") == ["Published"])
        #expect(await names(service(online: [estimate, Self.source("Published", atPlace: false)]), at: "The Pub") == ["Published"])
    }

    @Test func anEstimateBesideAPublishedFigureOfOneSourceIsLeftOut() async {
        let model = FakeSource { _ in [Self.food("Estimate", kind: .estimate, carbohydrate: 90), Self.food("Read", kind: .model)] }
        #expect(await names(service(online: [model])) == ["Read"])
    }

    @Test func oneAnswerForEachQuestionInOrder() async {
        let foods = [Food.test("Rice", usual: 100), .test("Beans", usual: 100)]
        let questions = ["beans", "gravel", "the", "rice", "beans"].map { FoodQuestion(food: $0) }
        let answers = await service(foods).answers(to: questions, at: nil)
        #expect(answers.map { $0.matches.map(\.food) } == [["Beans"], [], [], ["Rice"], ["Beans"]])
        #expect(await service(foods).answers(to: [], at: nil).isEmpty)
    }

    // MARK: Earlier records (3.4)

    private func record(
        _ name: String, asked: String = "pie", at place: String? = nil, kind: FoodSource.Kind = .publisher, page: String? = "https://example.com/pie",
        day: Double = 0
    ) throws {
        let source = FoodSource(kind: kind, name: "Maker", page: page.flatMap(URL.init), read: time - 86_400 * 30)
        let amount = MatchedAmount(servings: 2, grams: 300, isStated: true, source: source)
        let match = FoodMatch(food: name, figure: .per100Grams(30), source: source, amount: amount)
        try records.record([match.detail(asked: FoodQuestion(food: asked), place: place)], at: time - 86_400 * (20 - day))
    }

    @Test func anEarlierRecordOfTheSameWordsAndPlaceAnswersAndNothingIsAsked() async throws {
        try record("The pub's pie", asked: "the Pies", at: "The Pub")
        let online = Self.source("Online")
        let answers = await service([pie], online: [online]).answers(to: [FoodQuestion(food: "pie")], at: "the pub")
        #expect(online.asked.isEmpty)
        guard case .match(let match)? = answers.first else { Issue.record("not one match"); return }
        #expect(match.food == "The pub's pie" && match.figure == .per100Grams(30))
        let source = FoodSource(kind: .publisher, name: "Maker", page: URL(string: "https://example.com/pie"), read: time - 86_400 * 30)
        // The usual serving is one of the two that were eaten, and the source has the day it was first read.
        #expect(match.source == source)
        #expect(match.amount == MatchedAmount(grams: 150, isStated: false, source: source))
        // Another place's, and one with none, are not it.
        #expect(await names(service([pie], online: [online])) == ["Pie"])
        #expect(await names(service([pie], online: [Self.source("Tesco's pie")]), at: "Tesco") == ["Tesco's pie"])
    }

    @Test func aFoodOnceChosenFromSeveralIsTheAnswerAloneForTheAmountAskedNow() async throws {
        let foods = [Food.test("Bun, iced", carbohydrate: 40, usual: 100), .test("Bun, cream", carbohydrate: 60, usual: 100)]
        let service = service(foods)
        let question = FoodQuestion(food: "bun")
        guard case .choice(let choice) = await service.answers(to: [question], at: nil)[0] else { Issue.record("not a choice"); return }
        try records.record([choice[1].detail(asked: question, place: nil)], at: time - 60)
        let again = await service.answers(to: [FoodQuestion(food: "buns", amount: .grams(50))], at: nil)[0]
        guard case .match(let match) = again else { Issue.record("not one match"); return }
        #expect(match.food == "Bun, cream" && match.carbohydrate == 30 && match.fat == 10)
        #expect(match.source == FoodSource(kind: .table, name: "Table, 1, as monosaccharide", read: time))
    }

    /// Each is newer than the one that can answer, and none of them hides it.
    @Test func whatCannotAnswerAgainIsPassedOverForAnOlderRecordThatCan() async throws {
        try record("Published")
        try record("Estimate", kind: .estimate, page: nil, day: 1)
        try record("Quick add", kind: .quickAdd, page: nil, day: 2)
        try record("Tesco's", at: "Tesco", day: 3)
        try record("No longer in the database", kind: .table, page: nil, day: 4)
        #expect(await names(service([pie])) == ["Published"])
        try record("Newest", day: 5)
        #expect(await names(service([pie])) == ["Newest"])
        try store.presets.save(Preset(name: "Pie", carbs: 44))
        #expect(await names(service([pie])) == ["Pie"])
    }

    @Test func aDeletedRecordIsForgotten() async throws {
        try record("Published")
        let service = service([pie])
        #expect(await names(service) == ["Published"])
        try await records.storage.database.write { try $0.execute(sql: "DELETE FROM event") }
        #expect(await names(service) == ["Pie"])
    }

    @Test func recordsThatCannotBeReadLeaveTheOtherSources() async throws {
        try await records.storage.database.write { try $0.execute(sql: "DROP TABLE event") }
        let lines = Lines()
        #expect(await names(service([pie], log: lines.log)) == ["Pie"])
        #expect(lines.all.contains { $0.contains("event=earlier_records_failed code=") })
    }

    // MARK: One answer or several (2.4)

    private func answer(_ foods: [Food]) async -> FoodAnswer? {
        await service(foods).answers(to: [FoodQuestion(food: "bun")], at: nil).first
    }

    @Test func tenGramsApartIsTheFirstAndMoreIsAChoiceOfAll() async throws {
        let first = Food.test("Bun", carbohydrate: 40, usual: 100)
        func other(_ name: String, _ carbohydrate: Double) -> Food { .test(name, carbohydrate: carbohydrate, usual: 100) }
        let near = await service([other("Bun, iced", 40), other("Bun, plain", 50)]).answers(to: [FoodQuestion(food: "bun")], at: nil)
        guard case .match(let match) = near[0] else { Issue.record("not one match"); return }
        #expect(match.food == "Bun, iced")

        let far = try #require(await answer([other("Bun, iced", 40), other("Bun, plain", 45), other("Bun, cream", 50.1)]))
        guard case .choice(let choice) = far else { Issue.record("not a choice"); return }
        #expect(choice.map(\.food) == ["Bun, iced", "Bun, plain", "Bun, cream"])

        // A name that is the words alone is the food itself, whatever the others hold.
        guard case .match = try #require(await answer([first, other("Bun, cream", 90)])) else { Issue.record("not one match"); return }
    }

    @Test func aMissingAmountAmongSeveralIsAChoice() async throws {
        guard case .choice(let choice) = try #require(await answer([.test("Bun, iced"), .test("Bun, plain", usual: 100)])) else {
            Issue.record("not a choice")
            return
        }
        #expect(choice.map(\.carbohydrate) == [nil, 50])
        guard case .match(let one) = try #require(await answer([.test("Bun, iced")])) else { Issue.record("not one match"); return }
        #expect(one.carbohydrate == nil)
        #expect(one.figure == .per100Grams(50))
    }

    @Test func proteinAndFatPlayNoPart() async throws {
        var fatty = Food.test("Bun, iced", usual: 100)
        fatty.fat.value = 90
        guard case .match = try #require(await answer([fatty, .test("Bun, plain", usual: 100)])) else { Issue.record("not one match"); return }
    }

    // MARK: The limit (3.2, 3.5)

    /// The source never replies and ignores its cancellation, so the answer cannot have waited for it.
    @Test func atEightSecondsThePhoneAnswersAndTheRequestIsCancelled() async {
        let held = Self.source("Late", held: Gate()), lines = Lines()
        let service = service([pie], online: [held], log: lines.log)
        async let answers = names(service, at: "The Pub")
        await clock.isSlept()
        clock.advance(by: .milliseconds(7999))
        #expect(lines.all.isEmpty)
        clock.advance(by: .milliseconds(1))
        #expect(await answers == ["Pie"])
        await held.cancelled.wait()
        #expect(lines.all.first?.contains("timed_out=1") == true)
    }

    @Test func theWaitSetIsTheLimitAndAChangeAppliesFromTheNextCall() async {
        let held = Self.source("Late", held: Gate()), lines = Lines()
        let service = service([pie], online: [held], settings: LookupSettings(online: true, wait: 30), log: lines.log)
        for wait in [30, 5] {
            store.settings.write(LookupSettings(online: true, wait: wait))
            async let answers = names(service, at: "The Pub")
            await clock.isSlept()
            let before = lines.all.count
            clock.advance(by: .seconds(wait) - .milliseconds(1))
            for _ in 0..<1000 { await Task.yield() }
            #expect(lines.all.count == before)
            clock.advance(by: .milliseconds(1))
            #expect(await answers == ["Pie"])
        }
    }

    @Test func whatArrivedBeforeTheLimitIsUsed() async {
        let held = Self.source("Late", held: Gate()), second = Self.source("In time")
        let service = service(online: [held, second])
        async let answers = names(service)
        await clock.isSlept()
        while second.asked.isEmpty { await Task.yield() }
        // The reply is on its way once asked; the limit is behind it in line only after it has been given.
        for _ in 0..<1000 { await Task.yield() }
        clock.advance(by: .seconds(8))
        #expect(await answers == ["In time"])
    }

    /// A position that never comes leaves what needs no place.
    @Test func aPlaceNotFoundInTimeLeavesTheLookupWithoutOne() async {
        let places = FakePlaces("The Pub", held: Gate())
        let service = service([pie], online: [Self.source("Online")], places: places, settings: LookupSettings(online: true, useLocation: true))
        async let answers = service.answers(to: [FoodQuestion(food: "pie"), FoodQuestion(food: "cake")], at: nil)
        await clock.isSlept()
        for _ in 0..<1000 { await Task.yield() }
        clock.advance(by: .seconds(8))
        #expect(await answers.map { $0.matches.map(\.food) } == [["Pie"], ["Online"]])
    }

    // MARK: The switches (4.1, 4.2)

    @Test func withOnlineOffNothingIsAsked() async {
        let online = Self.source("Online"), places = FakePlaces("The Pub")
        let service = service([pie], online: [online], places: places, settings: LookupSettings(online: false, useLocation: true))
        #expect(await names(service, at: "The Pub") == ["Pie"])
        #expect(await names(service, "cake") == [])
        #expect(online.asked.isEmpty)
        #expect(places.count == 0)
    }

    @Test func thePositionIsReadOnlyWithItsSwitchOnAndNoPlaceNamed() async {
        let online = FakeSource(), places = FakePlaces("The Pub")
        _ = await names(service(online: [online], places: places))
        _ = await names(service(online: [online], places: places, settings: LookupSettings(online: true, useLocation: true)), at: "Tesco")
        #expect(places.count == 0)
        #expect(Set(online.asked.map(\.place)) == [nil, ["Tesco"]])
    }

    @Test func aPlaceFoundIsUsedAsOneNamed() async {
        let online = Self.source("The pub's pie", atPlace: true), places = FakePlaces("The Pub")
        let service = service([pie], online: [online], places: places, settings: LookupSettings(online: true, useLocation: true))
        #expect(await names(service) == ["The pub's pie"])
        #expect(online.asked == [.init(words: ["pie"], place: ["The", "Pub"])])
        // A place of nothing but white space names none.
        #expect(await names(service, at: " ") == ["The pub's pie"])
        #expect(places.count == 2)
    }

    @Test func withNoPlaceFoundTheDatabaseAnswers() async {
        let service = service(
            [pie], online: [Self.source("Online")], places: FakePlaces(nil), settings: LookupSettings(online: true, useLocation: true)
        )
        #expect(await names(service) == ["Pie"])
    }

    // MARK: Provenance, sameness and the log (2.7, 1.2)

    @Test func everySourceHasTheTimeOfTheCall() async throws {
        try store.presets.save(Preset(name: "Toast", carbs: 30))
        let questions = [FoodQuestion(food: "toast"), FoodQuestion(food: "pie"), FoodQuestion(food: "cake")]
        let answers = await service([pie], online: [Self.source("Cake")]).answers(to: questions, at: nil)
        #expect(answers.count == 3)
        for answer in answers {
            let match = try #require(answer.matches.first)
            #expect(match.source.read == time)
            #expect(match.amount?.source?.read == time)
        }
    }

    @Test func theSameQuestionsHaveTheSameAnswers() async {
        let service = service([pie, .test("Pie, large")], online: [Self.source("Cake")]), other: any FoodLookingUp = service
        let questions = [FoodQuestion(food: "pie", amount: .grams(80)), FoodQuestion(food: "cake")]
        let first = await service.answers(to: questions, at: nil)
        #expect(await service.answers(to: questions, at: nil) == first)
        #expect(await other.answers(to: questions, at: nil) == first)
    }

    /// Several foods are totalled from figures that are not rounded (2.5).
    @Test func aTotalIsRoundedOnce() async {
        let foods = [Food.test("Tea", carbohydrate: 0.4, usual: 100), .test("Water", carbohydrate: 0.4, usual: 100)]
        let answers = await service(foods).answers(to: [FoodQuestion(food: "tea"), FoodQuestion(food: "water")], at: nil)
        #expect(MealState.sum(answers.map { $0.matches[0].carbohydrate }).map(MealState.whole) == 1)
    }

    @Test func aLineHoldsNoFoodPlaceOrFigure() async throws {
        let lines = Lines()
        _ = await names(service([pie], online: [Self.source("Online")], log: lines.log), at: "The Pub")
        let line = try #require(lines.all.first)
        #expect(lines.all.count == 1)
        #expect(line.wholeMatch(of: /event=lookup ms=\d+ questions=1 online=1 timed_out=0/) != nil)
    }
}

/// The lines a service logs.
private final class Lines: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    var log: Log { Log(category: "lookup") { [self] _, line in lines.withLock { $0.append(line) } } }
}
