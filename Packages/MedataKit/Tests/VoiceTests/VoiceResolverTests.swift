import FoodLookup
import Foundation
import Records
import Testing
import Voice

/// The switch and the resolver (voice 1.2, 1.5, 2.1 to 2.5, 3.1, 4.3, 9.3). What is complete here is what gets
/// recorded, so the units, kind, grams and time are checked against what was said and what the lookup gave.
final class VoiceResolverTests {
    private let suite = "VoiceResolverTests-\(UUID())"
    private let defaults: UserDefaults
    private var presets: Presets { Presets(defaults: defaults) }
    private var settings: VoiceSettings.Store { VoiceSettings.Store(defaults: defaults) }

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
    }

    private func resolver(_ lookup: FakeLookup? = nil) -> VoiceResolver {
        VoiceResolver(lookup: lookup, presets: presets, settings: settings, now: { Clock.now }, zone: { Clock.zone })
    }

    private func food(_ phrase: String, place: String? = nil) -> SpokenRequest {
        .food(phrase: phrase, place: place, time: nil)
    }

    private func intake(_ resolution: Resolution) throws -> SpokenIntake {
        guard case .complete(.intake(let intake)) = resolution else {
            throw Unexpected(resolution: resolution)
        }
        return intake
    }

    private struct Unexpected: Error {
        let resolution: Resolution
    }

    // MARK: Settings

    @Test func theSwitchIsOffUntilWrittenAndComesBackAsWritten() {
        #expect(settings.read() == VoiceSettings())
        #expect(settings.read().bolusWhenNoKind == false)

        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(settings.read().bolusWhenNoKind)
        #expect(VoiceSettings.Store(defaults: defaults).read().bolusWhenNoKind)

        settings.write(VoiceSettings(bolusWhenNoKind: false))
        #expect(settings.read().bolusWhenNoKind == false)
    }

    @Test func theSettingsAreOneRowOfTheExport() {
        func row() -> [String] {
            settings.exportSettings().flatMap { [$0.owner, $0.key, $0.value] }
        }
        #expect(row() == ["voice", "voice.settings", #"{"bolusWhenNoKind":false}"#])
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(row() == ["voice", "voice.settings", #"{"bolusWhenNoKind":true}"#])
    }

    @Test func aStoredValueThatCannotBeReadIsTheSwitchOff() {
        defaults.set("not json", forKey: "voice.settings")
        #expect(settings.read().bolusWhenNoKind == false)
    }

    // MARK: A time (4.3)

    static let everyRequest: [SpokenRequest] = [
        .dose(units: 4, kind: .bolus, time: nil), .food(phrase: "a muffin", place: nil, time: nil),
        .carbohydrate(grams: 40, name: nil, time: nil), .glucose(value: 6.4, time: nil),
        .activity(kind: .walk, minutes: 30, time: nil),
    ]

    private static func at(_ time: String?, _ request: SpokenRequest) -> SpokenRequest {
        switch request {
        case .dose(let units, let kind, _): .dose(units: units, kind: kind, time: time)
        case .food(let phrase, let place, _): .food(phrase: phrase, place: place, time: time)
        case .carbohydrate(let grams, let name, _): .carbohydrate(grams: grams, name: name, time: time)
        case .glucose(let value, _): .glucose(value: value, time: time)
        case .activity(let kind, let minutes, _): .activity(kind: kind, minutes: minutes, time: time)
        }
    }

    @Test(arguments: everyRequest, ["at 23:15", "yesterday", "2026-12-31T14:31:00Z"])
    func aTimeLaterThanNowOrNotUnderstoodIsNeeded(_ request: SpokenRequest, said: String) async {
        let lookup = FakeLookup(.match(.food("Muffin", carbs: 48, grams: 100)))
        #expect(await resolver(lookup).resolve(Self.at(said, request)) == .needs(.time(said: said)))
        // Nothing is looked up for a request that cannot be recorded yet.
        #expect(await lookup.asked.isEmpty)
    }

    /// What the entry sheet reads, so that a request still missing a value keeps the time said of it.
    @Test func theTimeOfARequestIsReadWhateverElseItLacks() {
        let resolver = resolver()
        #expect(resolver.time(of: .dose(units: 4, kind: nil, time: "20 minutes ago")) == Clock.ago(minutes: 20))
        #expect(resolver.time(of: .dose(units: 4, kind: nil, time: nil)) == nil)
        #expect(resolver.time(of: .dose(units: 4, kind: nil, time: "at 23:15")) == nil)
        #expect(resolver.time(of: .food(phrase: "a muffin", place: nil, time: "yesterday")) == nil)
    }

    @Test func anIntakeOfAMatchHoldsItsFiguresInWholeGramsAndNoneWithoutAnAmount() throws {
        let table = FoodSource(kind: .table, name: "CoFID 2021")
        var match = FoodMatch(
            food: "Muffin", figure: .per100Grams(47.5), protein: .per100Grams(6.3), source: table,
            amount: MatchedAmount(grams: 150, isStated: true, source: nil)
        )
        let intake = try #require(SpokenIntake(of: match, spoken: "150 g of muffin", time: nil))
        // 71.25 g, 9.45 g, and no fat where the source gives none.
        #expect(intake == SpokenIntake(carbs: 71, protein: 9, fat: nil, name: "Muffin", match: match, spoken: "150 g of muffin"))
        match.amount = nil
        #expect(SpokenIntake(of: match, spoken: nil, time: nil) == nil)
    }

    @Test func aTimeSaidIsTheRecordsTime() async throws {
        let resolver = resolver(FakeLookup(.match(.food("Muffin", carbs: 48, grams: 100))))
        let then = Clock.ago(minutes: 20)
        #expect(await resolver.resolve(.dose(units: 4, kind: .bolus, time: "twenty minutes ago")) == .complete(.dose(units: 4, kind: .bolus, time: then)))
        #expect(await resolver.resolve(.glucose(value: 6.4, time: "20 min ago")) == .complete(.glucose(value: 6.4, time: then)))
        #expect(
            await resolver.resolve(.activity(kind: .walk, minutes: 30, time: "at 14:10"))
                == .complete(.activity(kind: .walk, minutes: 30, time: then))
        )
        #expect(try intake(await resolver.resolve(.carbohydrate(grams: 40, name: nil, time: "at 14:10"))).time == then)
        #expect(try intake(await resolver.resolve(.food(phrase: "a muffin", place: nil, time: "at 14:10"))).time == then)
        // The present moment is not later than now.
        #expect(await resolver.resolve(.dose(units: 4, kind: .bolus, time: "now")) == .complete(.dose(units: 4, kind: .bolus, time: Clock.now)))
    }

    @Test(arguments: everyRequest)
    func noTimeSaidIsNoTime(_ request: SpokenRequest) async throws {
        let resolution = await resolver(FakeLookup(.match(.food("Muffin", carbs: 48, grams: 100)))).resolve(request)
        guard case .complete(let understood) = resolution else {
            Issue.record("\(resolution)")
            return
        }
        switch understood {
        case .dose(_, _, let time), .glucose(_, let time), .activity(_, _, let time): #expect(time == nil)
        case .intake(let intake): #expect(intake.time == nil)
        }
        // Words that are only white space are no time said.
        #expect(await resolver().resolve(.dose(units: 4, kind: .bolus, time: " ")) == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    // MARK: A dose (1.2, 1.5)

    @Test(arguments: [nil, 0, 61, -4, 600])
    func unitsAbsentOrOutsideOneToSixtyAreNeeded(_ units: Int?) async {
        #expect(await resolver().resolve(.dose(units: units, kind: .bolus, time: nil)) == .needs(.units))
        // Before the kind, and whatever the switch.
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver().resolve(.dose(units: units, kind: nil, time: nil)) == .needs(.units))
    }

    @Test(arguments: [1, 4, 60])
    func unitsInRangeWithTheirKindAreComplete(_ units: Int) async {
        #expect(await resolver().resolve(.dose(units: units, kind: .basal, time: nil)) == .complete(.dose(units: units, kind: .basal, time: nil)))
    }

    @Test func withTheSwitchOffNoKindNeedsTheKind() async {
        #expect(await resolver().resolve(.dose(units: 4, kind: nil, time: nil)) == .needs(.kind))
    }

    @Test func withTheSwitchOnNoKindIsBolus() async {
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver().resolve(.dose(units: 4, kind: nil, time: nil)) == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    @Test func withTheSwitchOnBasalSaidIsBasal() async {
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver().resolve(.dose(units: 12, kind: .basal, time: nil)) == .complete(.dose(units: 12, kind: .basal, time: nil)))
    }

    @Test func withTheSwitchOffBolusSaidIsBolus() async {
        #expect(await resolver().resolve(.dose(units: 4, kind: .bolus, time: nil)) == .complete(.dose(units: 4, kind: .bolus, time: nil)))
    }

    /// The switch is read at each request, so a resolver made before it was turned follows it.
    @Test func theSwitchIsReadWhenARequestIsResolved() async {
        let resolver = resolver()
        settings.write(VoiceSettings(bolusWhenNoKind: true))
        #expect(await resolver.resolve(.dose(units: 4, kind: nil, time: nil)) == .complete(.dose(units: 4, kind: .bolus, time: nil)))
        settings.write(VoiceSettings(bolusWhenNoKind: false))
        #expect(await resolver.resolve(.dose(units: 4, kind: nil, time: nil)) == .needs(.kind))
    }

    // MARK: A stated figure (2.3)

    @Test func aStatedFigureIsRecordedAndNothingIsLookedUp() async throws {
        let lookup = FakeLookup(.match(.food("Carbs", carbs: 99, grams: 100)))
        let stated = try intake(await resolver(lookup).resolve(.carbohydrate(grams: 40, name: "pasta", time: nil)))
        #expect(stated == SpokenIntake(carbs: 40, name: "pasta", mark: HandEntry.manual))

        let phrase = try intake(await resolver(lookup).resolve(food("40 grams of carbs")))
        #expect(phrase == SpokenIntake(carbs: 40, mark: HandEntry.manual))
        let wordy = try intake(await resolver(lookup).resolve(food("forty grams of carbs for the pasta")))
        #expect(wordy.carbs == 40)
        #expect(wordy.match == nil)

        #expect(await lookup.asked.isEmpty)
    }

    @Test(arguments: [nil, 0, 1000, 1200])
    func statedGramsAbsentOrOutsideTheirRangeAreNeeded(_ grams: Int?) async {
        let lookup = FakeLookup(.match(.food("Carbs", carbs: 99, grams: 100)))
        #expect(await resolver(lookup).resolve(.carbohydrate(grams: grams, name: "pasta", time: nil)) == .needs(.carbohydrate(food: "pasta")))
        #expect(await resolver(lookup).resolve(.carbohydrate(grams: grams, name: nil, time: nil)) == .needs(.carbohydrate(food: "")))
        if let grams {
            #expect(await resolver(lookup).resolve(food("\(grams) grams of carbs")) == .needs(.carbohydrate(food: "")))
        }
        #expect(await lookup.asked.isEmpty)
    }

    @Test(arguments: [1, 999])
    func theEndsOfTheGramsRangeAreRecorded(_ grams: Int) async throws {
        #expect(try intake(await resolver().resolve(.carbohydrate(grams: grams, name: nil, time: nil))).carbs == grams)
    }

    // MARK: A food (2.1, 2.2, 2.4, 2.5, 3.1)

    @Test func aFoodIsLookedUpWithItsAmountAndPlace() async throws {
        let lookup = FakeLookup(.match(.food("Rice, boiled", carbs: 31.1, grams: 150, stated: true)))
        _ = await resolver(lookup).resolve(food("150 grams of rice", place: "the canteen"))
        _ = await resolver(lookup).resolve(food("two muffins"))
        _ = await resolver(lookup).resolve(food("a muffin"))
        #expect(
            await lookup.asked == [
                FoodQuestion(food: "rice", amount: .grams(150)), FoodQuestion(food: "muffins", amount: .count(2, of: nil)),
                FoodQuestion(food: "muffin"),
            ]
        )
        #expect(await lookup.places == ["the canteen", nil, nil])
    }

    @Test func aFoodsFiguresAreTheMatchsRounded() async throws {
        // 150 g at 31.1, 2.6 and 1.3 per 100 g: 46.65, 3.9 and 1.95.
        let match = FoodMatch.food("Rice, boiled", carbs: 31.1, protein: 2.6, fat: 1.3, grams: 150, stated: true)
        let recorded = try intake(await resolver(FakeLookup(.match(match))).resolve(food("150 grams of rice")))
        #expect(
            recorded == SpokenIntake(carbs: 47, protein: 4, fat: 2, name: "Rice, boiled", mark: HandEntry.manual, match: match, spoken: "150 grams of rice")
        )
    }

    /// Half a gram rounds away from zero, as `MealState.whole` rounds.
    @Test func halfAGramRoundsUp() async throws {
        let match = FoodMatch.food("Toast", carbs: 12.5, protein: 2.5, fat: 0.5, grams: 100)
        let recorded = try intake(await resolver(FakeLookup(.match(match))).resolve(food("toast")))
        #expect(recorded.carbs == 13)
        #expect(recorded.protein == 3)
        #expect(recorded.fat == 1)
    }

    @Test func proteinAndFatAreAbsentWhereTheMatchHasNone() async throws {
        let match = FoodMatch.food("Muffin", carbs: 48, grams: 100)
        let recorded = try intake(await resolver(FakeLookup(.match(match))).resolve(food("a muffin")))
        #expect(recorded.carbs == 48)
        #expect(recorded.protein == nil)
        #expect(recorded.fat == nil)
        #expect(recorded.alcohol == nil)
        #expect(recorded.match?.amount?.isStated == false)
    }

    @Test func aFoodOfNoCarbohydrateWithProteinIsComplete() async throws {
        let match = FoodMatch.food("Chicken breast", carbs: 0, protein: 32, fat: 3.6, grams: 120, stated: true)
        let recorded = try intake(await resolver(FakeLookup(.match(match))).resolve(food("120 grams of chicken breast")))
        #expect(recorded.carbs == 0)
        #expect(recorded.protein == 38)
        #expect(recorded.fat == 4)
    }

    @Test func aFoodNoSourceHasNeedsItsCarbohydrate() async {
        #expect(await resolver(FakeLookup(FoodAnswer.none)).resolve(food("a zzzz")) == .needs(.carbohydrate(food: "zzzz")))
    }

    @Test func withNoLookupAFoodNeedsItsCarbohydrate() async {
        #expect(await resolver(nil).resolve(food("two muffins")) == .needs(.carbohydrate(food: "muffins")))
    }

    @Test func severalMatchesNeedAChoiceAndTheChosenOneCompletes() async throws {
        let blueberry = FoodMatch.food("Blueberry muffin", carbs: 47.3, grams: 110)
        let english = FoodMatch.food("English muffin", carbs: 39.8, grams: 60)
        let lookup = FakeLookup(.choice([blueberry, english]))
        #expect(await resolver(lookup).resolve(food("a muffin")) == .needs(.whichFood([blueberry, english])))

        let recorded = try intake(await resolver(lookup).resolve(food("a muffin"), choosing: .food(english)))
        #expect(recorded == SpokenIntake(carbs: 24, name: "English muffin", mark: HandEntry.manual, match: english, spoken: "a muffin"))
        // The choice is not looked up again.
        #expect(await lookup.asked.count == 1)
    }

    @Test func aMatchWithNoAmountNeedsItAndTheAmountCompletes() async throws {
        let milk = FoodMatch.food("Milk, semi-skimmed", carbs: 4.7, protein: 3.5, fat: 1.7, grams: nil)
        let weighed = FoodMatch.food("Milk, semi-skimmed", carbs: 4.7, protein: 3.5, fat: 1.7, grams: 250, stated: true)
        let lookup = FakeLookup(.match(milk), .match(weighed))
        #expect(await resolver(lookup).resolve(food("a glass of milk")) == .needs(.amount(of: milk)))

        let recorded = try intake(await resolver(lookup).resolve(food("a glass of milk"), choosing: .amount(.grams(250))))
        #expect(recorded.carbs == 12)
        #expect(recorded.protein == 9)
        #expect(recorded.fat == 4)
        #expect(recorded.match == weighed)
        // The amount chosen takes the place of the one said.
        #expect(await lookup.asked == [FoodQuestion(food: "milk", amount: .count(1, of: "glass")), FoodQuestion(food: "milk", amount: .grams(250))])
    }

    @Test func aChosenMatchWithNoAmountThenNeedsItsAmount() async throws {
        let juice = FoodMatch.food("Orange juice", carbs: 8.8, grams: nil)
        let squash = FoodMatch.food("Orange squash", carbs: 1.2, grams: nil)
        let lookup = FakeLookup(.choice([juice, squash]), .match(.food("Orange juice", carbs: 8.8, grams: 200, stated: true)))
        #expect(await resolver(lookup).resolve(food("200 ml of orange juice")) == .needs(.whichFood([juice, squash])))
        #expect(await resolver(lookup).resolve(food("200 ml of orange juice"), choosing: .food(juice)) == .needs(.amount(of: juice)))
        #expect(try intake(await resolver(lookup).resolve(food("200 ml of orange juice"), choosing: .amount(.grams(200)))).carbs == 18)
    }

    // MARK: A quick add (9.3)

    @Test func aQuickAddsNameGivesItsValuesAndMark() async throws {
        try presets.save(Preset(name: "Porridge", carbs: 37, protein: 9, fat: 6))
        let lookup = FakeLookup(.match(.quickAdd("A pint", carbs: 17)), .match(.quickAdd("Porridge", carbs: 37)))

        let pint = try intake(await resolver(lookup).resolve(food("a pint")))
        #expect(pint == SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: "a pint"))

        let porridge = try intake(await resolver(lookup).resolve(food("porridge")))
        #expect(porridge == SpokenIntake(carbs: 37, protein: 9, fat: 6, name: "Porridge", mark: HandEntry.quickAdd, spoken: "porridge"))
    }

    @Test func aCountOfAQuickAddMultipliesEachValue() async throws {
        try presets.save(Preset(name: "Porridge", carbs: 37, protein: 9, fat: 6))
        let lookup = FakeLookup(.match(.quickAdd("A pint", carbs: 17, servings: 2)), .match(.quickAdd("Porridge", carbs: 37, servings: 2)))

        let pints = try intake(await resolver(lookup).resolve(food("two pints")))
        #expect(pints == SpokenIntake(carbs: 34, alcohol: 4.4, name: "A pint", mark: HandEntry.quickAdd, spoken: "two pints"))

        let porridge = try intake(await resolver(lookup).resolve(food("2 porridge")))
        #expect(porridge == SpokenIntake(carbs: 74, protein: 18, fat: 12, name: "Porridge", mark: HandEntry.quickAdd, spoken: "2 porridge"))
    }

    @Test func aWeightOrACountOfAMeasureSaidOfAQuickAddChangesNothing() async throws {
        let lookup = FakeLookup(.match(.quickAdd("A pint", carbs: 17)))
        for phrase in ["30 ml of a pint", "two glasses of a pint", "500 grams of a pint"] {
            let intake = try intake(await resolver(lookup).resolve(food(phrase)))
            #expect(intake == SpokenIntake(carbs: 17, alcohol: 2.2, name: "A pint", mark: HandEntry.quickAdd, spoken: phrase), "\(phrase)")
        }
    }

    @Test func twoQuickAddsOfOneNameNeedAChoiceAndTheChosenOneCompletes() async throws {
        let small = Preset(name: "Porridge", carbs: 27)
        let large = Preset(name: "Porridge", carbs: 45, protein: 11)
        try presets.save(small)
        try presets.save(large)
        let lookup = FakeLookup(.match(.quickAdd("Porridge", carbs: 27, servings: 2)))

        let resolution = await resolver(lookup).resolve(food("two porridge"))
        guard case .needs(.whichQuickAdd(let offered)) = resolution else {
            Issue.record("\(resolution)")
            return
        }
        #expect(Set(offered) == [small, large])

        let chosen = try intake(await resolver(lookup).resolve(food("two porridge"), choosing: .quickAdd(large)))
        #expect(chosen == SpokenIntake(carbs: 90, protein: 22, name: "Porridge", mark: HandEntry.quickAdd, spoken: "two porridge"))
    }

    // MARK: Glucose and activity (4.1, 4.2)

    @Test(arguments: [nil, 0.94, 30.06, 45, -6.4])
    func aGlucoseValueAbsentOrOutsideItsRangeIsNeeded(_ value: Double?) async {
        #expect(await resolver().resolve(.glucose(value: value, time: nil)) == .needs(.glucose))
    }

    /// Rounded to one decimal place, half away from zero, before the range is checked.
    @Test(arguments: [(6.4, 6.4), (6.44, 6.4), (6.45, 6.5), (0.95, 1.0), (30.04, 30.0), (1, 1), (30, 30)])
    func aGlucoseValueIsRoundedToOneDecimalPlace(_ said: Double, recorded: Double) async {
        #expect(await resolver().resolve(.glucose(value: said, time: nil)) == .complete(.glucose(value: recorded, time: nil)))
    }

    @Test func anActivityNeedsItsKindAndNotItsMinutes() async {
        #expect(await resolver().resolve(.activity(kind: nil, minutes: 30, time: nil)) == .needs(.activityKind))
        #expect(await resolver().resolve(.activity(kind: .swim, minutes: nil, time: nil)) == .complete(.activity(kind: .swim, minutes: nil, time: nil)))
        #expect(
            await resolver().resolve(.activity(kind: .waterPolo, minutes: 90, time: nil)) == .complete(.activity(kind: .waterPolo, minutes: 90, time: nil))
        )
    }
}
