import FoodLookup
import Foundation
import Records
import Synchronization
import Testing
import Voice

/// Gives set answers and keeps what it was asked.
private final class FakeLookup: FoodLookingUp {
    struct Call: Equatable { var questions: [FoodQuestion], place: String? }
    private let answer: FoodAnswer
    private let asked = Mutex<[Call]>([])
    var calls: [Call] { asked.withLock { $0 } }

    init(_ answer: FoodAnswer) { self.answer = answer }

    func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        asked.withLock { $0.append(Call(questions: questions, place: place)) }
        return questions.map { _ in answer }
    }
}

struct VoiceResolverTests {
    private let suite = DefaultsSuite()
    private var presets: Presets { Presets(defaults: suite.defaults) }
    private var settings: VoiceSettings.Store { VoiceSettings.Store(defaults: suite.defaults) }
    private static let table = FoodSource(kind: .table, name: "CoFID 2021")

    private func resolver(_ lookup: (any FoodLookingUp)? = nil) -> VoiceResolver {
        VoiceResolver(lookup: lookup, presets: presets, settings: settings, now: { Clock.now }, zone: { Clock.zone })
    }

    private func muffin(
        _ name: String = "Muffin", per100: Double = 47.8, protein: Double? = 6.25, fat: Double? = nil, grams: Double? = 80
    ) -> FoodMatch {
        FoodMatch(
            food: name, figure: .per100Grams(per100), protein: protein.map { .per100Grams($0) }, fat: fat.map { .per100Grams($0) },
            source: Self.table, amount: grams.map { MatchedAmount(grams: $0, isStated: false, source: Self.table) }
        )
    }

    // MARK: Times

    @Test(arguments: [
        SpokenRequest.dose(units: 4, kind: .bolus, time: "yesterday"), .food(phrase: "a muffin", place: nil, time: "yesterday"),
        .carbohydrate(grams: 40, name: nil, time: "yesterday"), .glucose(value: 6.4, time: "yesterday"),
        .activity(kind: .walk, minutes: nil, time: "yesterday"),
        // Before anything else that is missing.
        .dose(units: nil, kind: nil, time: "yesterday"),
    ]) func aTimeNotUnderstoodIsAskedFor(request: SpokenRequest) async {
        let lookup = FakeLookup(.match(muffin()))
        #expect(await resolver(lookup).resolve(request) == .needs(.time(said: "yesterday")))
        #expect(lookup.calls.isEmpty)
    }

    @Test func aTimeLaterThanNowIsAskedFor() async {
        let later = await resolver().resolve(.dose(units: 4, kind: .bolus, time: "at 14:21"))
        #expect(later == .needs(.time(said: "at 14:21")))
        let present = await resolver().resolve(.dose(units: 4, kind: .bolus, time: "at 14:20"))
        #expect(present == .complete(.dose(units: 4, kind: .bolus, time: Clock.now)))
    }

    @Test func aTimeSaidIsTheRecords() async {
        let result = await resolver().resolve(.glucose(value: 6.4, time: "twenty minutes ago"))
        #expect(result == .complete(.glucose(value: 6.4, time: Clock.ago(20))))
    }

    /// The sheet reads the time itself, so that what else is said is not lost to a time not understood.
    @Test func theTimeAndTheRestCanBeReadApart() async {
        let request = SpokenRequest.dose(units: 4, kind: nil, time: "twenty minutes ago")
        #expect(resolver().time(of: request) == Clock.ago(20))
        #expect(request.untimed == .dose(units: 4, kind: nil, time: nil))
        #expect(resolver().time(of: .glucose(value: 6.4, time: "yesterday")) == nil)
        #expect(resolver().time(of: .glucose(value: 6.4, time: "at 14:21")) == nil, "later than now")
        #expect(resolver().time(of: .glucose(value: 6.4, time: nil)) == nil)
    }

    /// Siri may hand a value over empty.
    @Test func anEmptyTimeWasNotSaid() async {
        #expect(await resolver().resolve(.dose(units: 4, kind: .basal, time: " ")) == .complete(.dose(units: 4, kind: .basal, time: nil)))
    }

    // MARK: Doses

    @Test(arguments: [nil, 0, -4, 61, 450]) func unitsOutOfRangeAreAskedFor(units: Int?) async {
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver().resolve(.dose(units: units, kind: .bolus, time: nil)) == .needs(.units))
        #expect(await resolver().resolve(.dose(units: units, kind: nil, time: nil)) == .needs(.units))
    }

    @Test(arguments: [
        (false, nil, nil), (true, nil, InsulinKind.bolus), (true, InsulinKind.basal, .basal), (true, .bolus, .bolus),
        (false, .bolus, .bolus), (false, .basal, .basal),
    ]) func theSwitchGivesOnlyAKindNotSaid(isOn: Bool, said: InsulinKind?, recorded: InsulinKind?) async {
        settings.write(VoiceSettings(bolusWhenNoKind: isOn))
        let result = await resolver().resolve(.dose(units: 12, kind: said, time: nil))
        #expect(result == recorded.map { .complete(.dose(units: 12, kind: $0, time: nil)) } ?? .needs(.kind))
    }

    /// The switch is read at each request, not when the resolver is made.
    @Test func theSwitchIsReadEachTime() async {
        let resolver = resolver()
        #expect(await resolver.resolve(.dose(units: 4, kind: nil, time: nil)) == .needs(.kind))
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver.resolve(.dose(units: 4, kind: nil, time: nil)) == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    /// From the words to the dose, with the switch on: a basal dose is never taken for a bolus.
    @Test(arguments: ["12 units basal", "12 units, basal", "12 units of long-acting", "12 units basil", "12 units background insulin"])
    func aBasalDoseSaidIsBasalWithTheSwitchOn(words: String) async throws {
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        let parsed = SentenceParser().parse(words)
        try #require(parsed.count == 1)
        let result = await resolver().resolve(try #require(parsed[0].request))
        #expect(result == .complete(.dose(units: 12, kind: .basal, time: nil)))
    }

    // MARK: Stated carbohydrate

    @Test func aStatedFigureIsNotLookedUp() async {
        let lookup = FakeLookup(.match(muffin()))
        let resolver = resolver(lookup)
        #expect(await resolver.resolve(.carbohydrate(grams: 40, name: nil, time: nil)) == .complete(.intake(SpokenIntake(carbs: 40))))
        #expect(await resolver.resolve(.food(phrase: "40 grams of carbs", place: nil, time: nil)) == .complete(.intake(SpokenIntake(carbs: 40))))
        let named = await resolver.resolve(.food(phrase: "a muffin with 40 grams of carbs", place: nil, time: "an hour ago"))
        #expect(named == .complete(.intake(SpokenIntake(carbs: 40, name: "muffin", time: Clock.ago(60)))))
        #expect(lookup.calls.isEmpty)
    }

    @Test func aStatedFigureOutOfRangeIsAskedFor() async {
        let lookup = FakeLookup(.match(muffin()))
        let resolver = resolver(lookup)
        #expect(await resolver.resolve(.carbohydrate(grams: nil, name: "Porridge", time: nil)) == .needs(.carbohydrate(food: "Porridge")))
        #expect(await resolver.resolve(.carbohydrate(grams: 1000, name: nil, time: nil)) == .needs(.carbohydrate(food: "")))
        #expect(await resolver.resolve(.food(phrase: "40.5 grams of carbs", place: nil, time: nil)) == .needs(.carbohydrate(food: "")))
        #expect(lookup.calls.isEmpty)
    }

    // MARK: Foods

    @Test func theLookupIsAskedTheFoodItsAmountAndThePlace() async {
        let lookup = FakeLookup(.match(muffin()))
        _ = await resolver(lookup).resolve(.food(phrase: "two muffins", place: "Insomnia", time: nil))
        #expect(lookup.calls == [.init(questions: [FoodQuestion(food: "muffins", amount: .count(2, of: nil))], place: "Insomnia")])
    }

    @Test func aFoodTakesItsMatchsFigures() async {
        // 38.24, 5.0 and none.
        let match = muffin()
        let result = await resolver(FakeLookup(.match(match))).resolve(.food(phrase: "a muffin", place: nil, time: nil))
        #expect(result == .complete(.intake(SpokenIntake(carbs: 38, protein: 5, name: "Muffin", match: match, spoken: "a muffin"))))
    }

    @Test func figuresAreRoundedHalfAwayFromZero() async throws {
        let match = muffin(per100: 12.5, protein: 0.5, fat: 0.4, grams: 100)
        let result = await resolver(FakeLookup(.match(match))).resolve(.food(phrase: "a muffin", place: nil, time: nil))
        guard case .complete(.intake(let intake)) = result else { Issue.record("\(result)"); return }
        #expect(intake.carbs == 13)
        #expect(intake.protein == 1)
        #expect(intake.fat == 0)
    }

    @Test func aFoodWithNoCarbohydrateIsAnIntake() async {
        let match = muffin("Egg", per100: 0, protein: 12, fat: 9, grams: 50)
        let result = await resolver(FakeLookup(.match(match))).resolve(.food(phrase: "an egg", place: nil, time: nil))
        #expect(result == .complete(.intake(SpokenIntake(carbs: 0, protein: 6, fat: 5, name: "Egg", match: match, spoken: "an egg"))))
    }

    @Test func aFoodNoSourceHasNeedsItsCarbohydrate() async {
        let request = SpokenRequest.food(phrase: "two zzzz", place: nil, time: nil)
        #expect(await resolver(nil).resolve(request) == .needs(.carbohydrate(food: "zzzz")))
        #expect(await resolver(FakeLookup(.none)).resolve(request) == .needs(.carbohydrate(food: "zzzz")))
    }

    @Test func severalFoodsAreChosenBetween() async {
        let plain = muffin(), blueberry = muffin("Blueberry muffin", per100: 60, protein: nil)
        let lookup = FakeLookup(.choice([plain, blueberry]))
        let request = SpokenRequest.food(phrase: "a muffin", place: nil, time: nil)
        #expect(await resolver(lookup).resolve(request) == .needs(.whichFood([plain, blueberry])))
        #expect(await resolver(lookup).resolve(request, choosing: .food(blueberry))
            == .complete(.intake(SpokenIntake(carbs: 48, name: "Blueberry muffin", match: blueberry, spoken: "a muffin"))))
        #expect(lookup.calls.count == 1)
    }

    /// The amount is put with the food it was asked for, also where that food was chosen from several.
    @Test func aChosenFoodWithNoAmountNeedsOne() async {
        let milk = muffin("Milk", per100: 4.7, protein: nil, grams: nil), oat = muffin("Oat milk", per100: 7, grams: nil)
        let lookup = FakeLookup(.choice([milk, oat]))
        let request = SpokenRequest.food(phrase: "a glass of milk", place: nil, time: nil)
        #expect(await resolver(lookup).resolve(request, choosing: .food(milk)) == .needs(.amount(of: milk)))

        var weighed = milk
        weighed.amount = MatchedAmount(grams: 200, isStated: true, source: nil)
        #expect(await resolver(lookup).resolve(request, choosing: .amount(.grams(200), of: milk))
            == .complete(.intake(SpokenIntake(carbs: 9, name: "Milk", match: weighed, spoken: "a glass of milk"))))
        // Two glasses are still no weight.
        #expect(await resolver(lookup).resolve(request, choosing: .amount(.count(2, of: "glass"), of: milk)) == .needs(.amount(of: milk)))
        #expect(lookup.calls.isEmpty)
    }

    /// A weight given for a match that has one: every figure follows it, those per serving too.
    @Test func anotherWeightChangesEveryFigureInProportion() async throws {
        var match = FoodMatch(
            food: "Muffin", figure: .perServing(48), protein: .per100Grams(6), fat: .perServing(16),
            source: FoodSource(kind: .publisher, name: "Insomnia"), amount: MatchedAmount(grams: 120, isStated: false, source: nil)
        )
        let request = SpokenRequest.food(phrase: "a muffin", place: nil, time: nil)
        for (grams, carbs, protein, fat) in [(60.0, 24, 4, 8), (180, 72, 11, 24), (120, 48, 7, 16)] {
            guard case .complete(.intake(let intake)) = await resolver().resolve(request, choosing: .amount(.grams(grams), of: match)) else {
                Issue.record("\(grams) g")
                return
            }
            #expect([intake.carbs, intake.protein, intake.fat] == [carbs, protein, fat])
            match = try #require(intake.match)
            #expect(match.amount?.grams == grams)
            #expect(match.amount?.isStated == true)
        }
    }

    // MARK: Quick adds

    private func quickAdd(_ name: String, servings: Double = 1) -> FakeLookup {
        let source = FoodSource(kind: .quickAdd, name: "Quick add")
        return FakeLookup(.match(FoodMatch(
            food: name, figure: .perServing(17), source: source,
            amount: MatchedAmount(servings: servings, grams: nil, isStated: servings != 1, source: source)
        )))
    }

    @Test func aQuickAddGivesItsValuesAndMark() async throws {
        try presets.save(Preset(name: "Porridge", carbs: 27, protein: 5, fat: 3))
        let porridge = await resolver(quickAdd("Porridge")).resolve(.food(phrase: "porridge", place: nil, time: nil))
        #expect(porridge == .complete(.intake(SpokenIntake(
            carbs: 27, protein: 5, fat: 3, name: "Porridge", mark: HandEntry.quickAdd, spoken: "porridge"
        ))))
        let pint = await resolver(quickAdd("A pint")).resolve(.food(phrase: "a pint", place: nil, time: nil))
        #expect(pint == .complete(.intake(SpokenIntake(
            carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint"
        ))))
    }

    @Test func aCountMultipliesEveryValue() async throws {
        try presets.save(Preset(name: "Stout", carbs: 17, protein: 2, fat: 1, alcohol: 2.2))
        let result = await resolver(quickAdd("Stout", servings: 2)).resolve(.food(phrase: "two stouts", place: nil, time: nil))
        #expect(result == .complete(.intake(SpokenIntake(
            carbs: 34, protein: 4, fat: 2, alcohol: 4.4, name: "Stout", mark: HandEntry.quickAdd, spoken: "two stouts"
        ))))
    }

    @Test func quickAddsOfOneNameAreChosenBetween() async throws {
        let small = Preset(name: "Soup", carbs: 12), large = Preset(name: "Soup", carbs: 30)
        try presets.save(small)
        try presets.save(large)
        let request = SpokenRequest.food(phrase: "two soups", place: nil, time: nil)
        let asked = await resolver(quickAdd("Soup", servings: 2)).resolve(request)
        guard case .needs(.whichQuickAdd(let named)) = asked else { Issue.record("\(asked)"); return }
        #expect(Set(named) == [small, large])
        #expect(await resolver().resolve(request, choosing: .quickAdd(large))
            == .complete(.intake(SpokenIntake(carbs: 60, name: "Soup", mark: HandEntry.quickAdd, spoken: "two soups"))))
    }

    // MARK: Glucose and activity

    @Test func glucoseIsRoundedBeforeItsRangeIsChecked() async {
        for (said, recorded) in [(6.44, 6.4), (6.46, 6.5), (0.96, 1.0), (30.04, 30.0)] {
            #expect(await resolver().resolve(.glucose(value: said, time: nil)) == .complete(.glucose(value: recorded, time: nil)))
        }
        for said in [nil, 0.94, 30.06, 120, .nan] as [Double?] {
            #expect(await resolver().resolve(.glucose(value: said, time: nil)) == .needs(.glucose))
        }
    }

    @Test func anActivityNeedsOnlyItsKind() async {
        #expect(await resolver().resolve(.activity(kind: nil, minutes: 30, time: nil)) == .needs(.activityKind))
        #expect(await resolver().resolve(.activity(kind: .swim, minutes: nil, time: nil)) == .complete(.activity(kind: .swim, minutes: nil, time: nil)))
        #expect(await resolver().resolve(.activity(kind: .walk, minutes: 30, time: nil)) == .complete(.activity(kind: .walk, minutes: 30, time: nil)))
    }
}
