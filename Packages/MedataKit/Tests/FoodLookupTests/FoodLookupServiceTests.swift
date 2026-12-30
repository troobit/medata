import Estimation
import Foundation
import Platform
import Records
import Synchronization
import Testing
@testable import FoodLookup

/// The service over fakes for everything outside it: no network, no position and no waiting.
final class FoodLookupServiceTests {
    private let suite = "FoodLookupServiceTests-\(UUID())"
    private let defaults: UserDefaults
    private var settings: LookupSettings.Store { LookupSettings.Store(defaults: defaults) }
    private let adds = QuickAdds([Preset(name: "Pie", carbs: 45)])
    private let read = Date(timeIntervalSince1970: 1_800_000_000)

    /// `pie` is also a quick add; `bun` and `rice` are in the database alone.
    private let index = FoodIndex([
        food("pie", name: "Pie", carbohydrate: 30, usual: 100),
        food("bun", name: "Bun", carbohydrate: 50, usual: 100),
        food("rice_boiled", name: "Rice, boiled", carbohydrate: 30, usual: 100),
        food("rice_fried", name: "Rice, fried", carbohydrate: 35, usual: 100),
    ])

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func switches(online: Bool, useLocation: Bool = false) {
        settings.write(LookupSettings(online: online, useLocation: useLocation))
    }

    private func service(
        _ online: [any OnlineFoodSource] = [], places: (any PlaceFinding)? = nil, index: FoodIndex? = nil,
        clock: TestClock = TestClock()
    ) -> FoodLookupService {
        let read = read
        return FoodLookupService(
            presets: adds.presets, index: index ?? self.index, settings: settings, online: online, places: places,
            clock: clock, now: { read }
        )
    }

    private func ask(
        _ service: FoodLookupService, _ food: String, _ amount: FoodAmount? = nil, at place: String? = nil
    ) async -> FoodAnswer {
        await service.answers(to: [FoodQuestion(food: food, amount: amount)], at: place)[0]
    }

    /// The names of the foods an answer holds, one for a match.
    private func names(_ answer: FoodAnswer) -> [String] {
        switch answer {
        case .match(let match): [match.food]
        case .choice(let matches): matches.map(\.food)
        case .none: []
        }
    }

    // MARK: Order (3.1)

    @Test func aQuickAddAnswersBeforeEverythingAndNothingElseIsAsked() async {
        switches(online: true, useLocation: true)
        let source = FakeSource([onlineFood("Online pie")], atPlace: [onlineFood("Pub pie")])
        let places = FakePlaces("The Crown")
        let answer = await ask(service([source], places: places), "pie")

        guard case .match(let match) = answer else { Issue.record("\(answer)"); return }
        #expect(match.source.kind == .quickAdd)
        #expect(match.carbohydrate == 45)
        #expect(source.asked.isEmpty)
        #expect(places.count == 0)
    }

    @Test func aPlacesFoodComesBeforeTheDatabaseAndTheDatabaseAnswersWhereThePlaceHasNone() async {
        switches(online: true)
        let source = FakeSource([onlineFood("Online bun")], atPlace: [onlineFood("Crown bun")])
        #expect(names(await ask(service([source]), "bun", at: "The Crown")) == ["Crown bun"])
        // The database has it, so nothing is asked with no place.
        #expect(source.asked == [Asked(words: ["bun"], place: ["crown"])])

        let without = FakeSource([onlineFood("Online bun")])
        #expect(names(await ask(service([without]), "bun", at: "The Crown")) == ["Bun"])
        #expect(names(await ask(service([without]), "bun")) == ["Bun"])
    }

    @Test func aFoodOnlyOnlineIsAnsweredThereAfterThePlaceHasNone() async {
        switches(online: true)
        let source = FakeSource([onlineFood("Oat bar")])
        #expect(names(await ask(service([source]), "oat bar", at: "The Crown")) == ["Oat bar"])
        #expect(Set(source.asked) == [Asked(words: ["oat", "bar"], place: nil), Asked(words: ["oat", "bar"], place: ["crown"])])
    }

    @Test func theFirstSourceInTheListAnswersWhateverOrderTheyReturnIn() async {
        switches(online: true)
        let gate = Gate()
        let slow = FakeSource { _ in
            await gate.wait()
            return [onlineFood("First")]
        }
        let fast = FakeSource([onlineFood("Second")])
        let service = service([slow, fast])
        async let answer = service.answers(to: [FoodQuestion(food: "oat bar")], at: nil)[0]
        await until { gate.held == 1 && fast.asked.count == 1 }
        gate.release()

        #expect(names(await answer) == ["First"])
    }

    @Test func aSourceAddedAtTheEndChangesNoAnswer() async {
        switches(online: true)
        let first = FakeSource([onlineFood("First")])
        let added = FakeSource([onlineFood("Added")])
        #expect(await ask(service([first]), "oat bar") == ask(service([first, added]), "oat bar"))
        #expect(names(await ask(service([FakeSource(), added]), "oat bar")) == ["Added"])
    }

    @Test func anEstimateIsGivenOnlyWhereNothingElseHasTheFood() async {
        switches(online: true)
        let model = FakeSource([onlineFood("Guess", kind: .estimate)], atPlace: [onlineFood("Pub guess", kind: .estimate)])
        let published = FakeSource([onlineFood("Published")])

        #expect(names(await ask(service([model, published]), "oat bar")) == ["Published"])
        #expect(names(await ask(service([model]), "oat bar")) == ["Guess"])
        // The database has it, so neither the estimate at the place nor any other is given.
        #expect(names(await ask(service([model]), "bun", at: "The Crown")) == ["Bun"])
        #expect(names(await ask(service([model]), "oat bar", at: "The Crown")) == ["Pub guess"])
    }

    @Test func oneAnswerForEachQuestionInOrder() async {
        switches(online: false)
        let questions = ["bun", "nothing of the kind", "pie", "", "bun"].map { FoodQuestion(food: $0) }
        let answers = await service().answers(to: questions, at: nil)

        #expect(answers.map(names) == [["Bun"], [], ["Pie"], [], ["Bun"]])
    }

    // MARK: Online amounts (2.3, 2.5)

    private func online(_ food: OnlineFood, _ amount: FoodAmount? = nil) async -> FoodMatch? {
        switches(online: true)
        guard case .match(let match) = await ask(service([FakeSource([food])]), "oat bar", amount) else { return nil }
        return match
    }

    @Test func anOnlineFoodPer100GramsUsesTheSourcesServingAndNamesIt() async throws {
        let food = onlineFood("Oat bar", carbohydrate: 60, serving: 40)
        var source = food.source
        source.read = read

        let one = try #require(await online(food))
        #expect(one.amount == MatchedAmount(servings: 1, grams: 40, isStated: false, source: source))
        #expect(one.carbohydrate == 24)
        #expect(one.source == source)
        #expect(await online(food, .count(2, of: nil))?.carbohydrate == 48)
        let weighed = try #require(await online(food, .grams(50)))
        #expect(weighed.carbohydrate == 30)
        #expect(weighed.amount?.source == nil)
    }

    @Test(arguments: [FoodAmount.count(1, of: "pint"), .count(2, of: "slices"), .count(0, of: nil), .grams(0)])
    func anAmountAnOnlineFoodCannotTakeIsMissing(asked: FoodAmount) async throws {
        let match = try #require(await online(onlineFood("Oat bar", serving: 40), asked))
        #expect(match.amount == nil)
        #expect(match.carbohydrate == nil)
    }

    @Test func aFigureForAServingIsMultipliedByServingsAlone() async throws {
        let dish = onlineFood("Oat bar", serving: nil, figure: .perServing(63))

        #expect(await online(dish)?.carbohydrate == 63)
        #expect(await online(dish, .count(2, of: nil))?.carbohydrate == 126)
        // A weight must not be read as one serving.
        for asked in [FoodAmount.grams(200), .count(2, of: "slices"), .count(0, of: nil)] {
            let match = try #require(await online(dish, asked))
            #expect(match.amount == nil, "\(asked)")
            #expect(match.carbohydrate == nil, "\(asked)")
        }
        let weighed = try #require(await online(onlineFood("Oat bar", serving: 300, figure: .perServing(63)), .count(2, of: nil)))
        #expect(weighed.amount?.grams == 600)
        #expect(weighed.carbohydrate == 126)
    }

    @Test(arguments: [nil, 0.0, -30])
    func aSourceWithNoServingLeavesTheAmountMissing(serving: Double?) async throws {
        let match = try #require(await online(onlineFood("Oat bar", serving: serving)))
        #expect(match.amount == nil)
    }

    // MARK: One answer or several (2.4)

    private func choice(_ first: Double, _ second: Double, protein: Double = 0) async -> FoodAnswer {
        switches(online: false)
        let index = FoodIndex([
            food("first", name: "Cake, plain", carbohydrate: first, protein: 0, usual: 100),
            food("second", name: "Cake, fruit", carbohydrate: second, protein: protein, usual: 100),
        ])
        return await ask(service(index: index), "cake")
    }

    @Test(arguments: [(20.0, 30.0), (30, 20), (0.1, 10.1), (40, 40)])
    func tenGramsApartGivesTheFirst(first: Double, second: Double) async {
        let answer = await choice(first, second, protein: 90)
        guard case .match(let match) = answer else { Issue.record("\(answer)"); return }
        #expect(match.food == "Cake, plain")
    }

    @Test(arguments: [(20.0, 30.1), (30.1, 20)])
    func moreThanTenGramsApartIsAChoiceOfAllBestFirst(first: Double, second: Double) async {
        let answer = await choice(first, second)
        guard case .choice = answer else { Issue.record("\(answer)"); return }
        #expect(names(answer) == ["Cake, plain", "Cake, fruit"])
    }

    @Test func aMissingAmountIsAChoice() async {
        switches(online: false)
        let index = FoodIndex([
            food("first", name: "Cake, plain", carbohydrate: 20, usual: 100),
            food("second", name: "Cake, fruit", carbohydrate: 20),
        ])
        guard case .choice(let matches) = await ask(service(index: index), "cake") else { Issue.record("not a choice"); return }
        #expect(matches.count == 2)
    }

    @Test func aChoiceIsDecidedOnTheAmountAsked() async {
        switches(online: false)
        // 30 and 35 per 100 g: 5 g apart for the usual 100 g, 15 g apart for 300 g.
        #expect(names(await ask(service(), "rice")) == ["Rice, boiled"])
        #expect(names(await ask(service(), "rice", .grams(300))) == ["Rice, boiled", "Rice, fried"])
    }

    @Test func nothingIsNone() async {
        switches(online: true)
        #expect(await ask(service([FakeSource()]), "nothing of the kind") == .none)
    }

    // MARK: The limit (3.2)

    @Test(arguments: [false, true])
    func atEightSecondsThePhonesAnswerIsGivenAndTheRequestCancelled(ignoringCancellation: Bool) async {
        switches(online: true)
        let gate = Gate()
        let held = FakeSource { _ in
            await gate.wait(ignoringCancellation: ignoringCancellation)
            return [onlineFood("Too late")]
        }
        let clock = TestClock()
        let service = service([held], clock: clock)
        async let answers = service.answers(to: [FoodQuestion(food: "bun"), FoodQuestion(food: "oat bar")], at: "The Crown")
        // The bun at the place, and the oat bar with it and without.
        await until { gate.held == 3 && clock.sleepers == 1 }
        clock.advance(by: .milliseconds(7999))
        #expect(clock.sleepers == 1)
        clock.advance(by: .milliseconds(1))

        #expect(await answers.map(names) == [["Bun"], []])
        #expect(gate.cancelled == 3)
        gate.release()
    }

    @Test func whatArrivedBeforeTheLimitIsUsed() async throws {
        switches(online: true)
        let gate = Gate()
        let held = FakeSource { _ in
            await gate.wait()
            return [onlineFood("Too late")]
        }
        let fast = FakeSource([onlineFood("In time")])
        let clock = TestClock()
        let service = service([held, fast], clock: clock)
        async let answer = service.answers(to: [FoodQuestion(food: "oat bar")], at: nil)[0]
        await until { gate.held == 1 && fast.asked.count == 1 && clock.sleepers == 1 }
        // The reply is handed on just after the source returns; nothing is timed by this wait.
        try await Task.sleep(for: .milliseconds(100))
        clock.advance(by: .seconds(8))

        #expect(names(await answer) == ["In time"])
    }

    @Test func aPlaceSearchThatDoesNotEndIsUnderTheSameLimit() async {
        switches(online: true, useLocation: true)
        let gate = Gate()
        let places = FakePlaces {
            await gate.wait()
            return "The Crown"
        }
        let source = FakeSource(atPlace: [onlineFood("Crown bun")])
        let clock = TestClock()
        let service = service([source], places: places, clock: clock)
        async let answer = service.answers(to: [FoodQuestion(food: "bun")], at: nil)[0]
        await until { gate.held == 1 && clock.sleepers == 1 }
        clock.advance(by: .seconds(8))

        #expect(names(await answer) == ["Bun"])
        #expect(source.asked.isEmpty)
    }

    // MARK: Switches (4.1, 4.2)

    @Test func withOnlineOffNothingOutsideThePhoneIsAsked() async {
        switches(online: false, useLocation: true)
        let source = FakeSource([onlineFood("Oat bar")])
        let places = FakePlaces("The Crown")
        let clock = TestClock()
        let service = service([source], places: places, clock: clock)

        #expect(await ask(service, "oat bar", at: "The Crown") == .none)
        #expect(names(await ask(service, "bun")) == ["Bun"])
        #expect(source.asked.isEmpty)
        #expect(places.count == 0)
        #expect(clock.sleepers == 0)
    }

    @Test func thePlaceIsNotSearchedForWithLocationOffOrAPlaceNamed() async {
        switches(online: true)
        let places = FakePlaces("The Crown")
        _ = await ask(service([FakeSource()], places: places), "bun")
        switches(online: true, useLocation: true)
        _ = await ask(service([FakeSource()], places: places), "bun", at: "The Bell")

        #expect(places.count == 0)
    }

    @Test func aFoundPlaceIsPassedOnAsANamedOneIs() async {
        switches(online: true, useLocation: true)
        let source = FakeSource(atPlace: [onlineFood("Crown bun")])
        let places = FakePlaces("The Crown")

        #expect(names(await ask(service([source], places: places), "bun")) == ["Crown bun"])
        #expect(source.asked == [Asked(words: ["bun"], place: ["crown"])])
        #expect(places.count == 1)
        #expect(names(await ask(service([source], places: FakePlaces(nil)), "bun")) == ["Bun"])
    }

    // MARK: What a match carries (1.2, 2.7)

    @Test func everyMatchCarriesWhenItWasReadAndTheSameQuestionGivesTheSameAnswer() async {
        switches(online: true)
        let service = service([FakeSource([onlineFood("Oat bar")])])
        let questions = ["pie", "bun", "rice", "oat bar"].map { FoodQuestion(food: $0) }
        let first = await service.answers(to: questions, at: nil)
        let other = service
        #expect(await other.answers(to: questions, at: nil) == first)

        for answer in first {
            guard case .match(let match) = answer else { Issue.record("\(answer)"); continue }
            #expect(match.source.read == read)
            #expect(match.amount?.source?.read == read)
        }
    }

    @Test func theLogLineCarriesCountsAndNothingElse() async {
        switches(online: false)
        let lines = Mutex<[String]>([])
        var service = service()
        service.log = Log(category: "lookup") { _, line in lines.withLock { $0.append(line) } }
        _ = await service.answers(to: [FoodQuestion(food: "bun"), FoodQuestion(food: "pie")], at: "The Crown")

        let logged = lines.withLock { $0 }
        #expect(logged.count == 1)
        #expect(logged.first?.wholeMatch(of: /event=lookup ms=\d+ questions=2 online=0 timed_out=0/) != nil)
    }
}
