import Foundation
import Testing
@testable import Dosing

/// The assumed usual meal (dosing 14.2 to 14.5, 5.5).
struct UsualMealTests {
    /// A correction at 09:00 with a 6 U bolus at 07:40 and a usual meal of 40 g from 07:00 to 09:00.
    private static let inputs = DoseInputs(
        subject: nil, reference: at(9, 0),
        settings: DoseSettings(usualMeal: UsualMeal(startMinute: 7 * 60, endMinute: 9 * 60, grams: 40)),
        boluses: [bolus(1, 6, at(7, 40))]
    )

    private func calculate(_ inputs: DoseInputs) throws -> DoseWorking {
        try #require(DoseCalculator.calculate(inputs))
    }

    private func assumed(_ working: DoseWorking) -> [UncoveredItem] {
        working.uncovered.items.filter { if case .assumed = $0.source { true } else { false } }
    }

    @Test func aBolusInTheWindowWithNoFoodIsCoveredByAnItemMarkedAssumed() throws {
        let working = try calculate(Self.inputs)

        let item = try #require(working.uncovered.items.first)
        #expect(working.uncovered.items.count == 1)
        #expect(item.source == .assumed(bolus: id(1), units: 6, time: at(7, 40)))
        #expect((item.grams, item.time, item.band, item.ratio) == (40, at(7, 40), .breakfast, Tenths(raw: 50)))
        #expect(item.needed == Tenths(raw: 80))
        #expect(item.fraction == InsulinCurve.fractionRemaining(minutes: 80))
        // Coverage is unchanged by the assumption, and nothing is named as missing a bolus.
        #expect(working.coverage == nil)
        #expect(working.unbolused.isEmpty)
        #expect(working.remaining.units == tenths(6 * InsulinCurve.fractionRemaining(minutes: 80)))
        #expect(working.uncovered.units == tenths(8 * InsulinCurve.fractionRemaining(minutes: 80)))
    }

    @Test func withNoUsualMealSetNothingIsAssumed() throws {
        var inputs = Self.inputs
        inputs.settings.usualMeal = nil
        #expect(try calculate(inputs).uncovered.items.isEmpty)
    }

    @Test(arguments: [(45.0, false), (46, true), (-45, false), (-46, true)])
    func aCarbohydrateEventWithin45MinutesOfTheBolusPreventsIt(away: Double, isAssumed: Bool) throws {
        var inputs = Self.inputs
        inputs.carbohydrate = [intake(2, 10, at(7, 40).adding(minutes: away))]
        #expect(assumed(try calculate(inputs)).count == (isAssumed ? 1 : 0))
    }

    /// Any stored meal or intake near the bolus, whatever its total.
    @Test func aMealWithNoTotalNearTheBolusPreventsIt() throws {
        var inputs = Self.inputs
        inputs.carbohydrate = [CarbohydrateEvent(id: id(2), kind: .meal, time: at(7, 50), grams: nil)]
        #expect(try calculate(inputs).uncovered.items.isEmpty)
    }

    @Test(arguments: [(45.0, false), (46, true)])
    func aSubjectWithin45MinutesOfTheBolusPreventsIt(away: Double, isAssumed: Bool) throws {
        var inputs = Self.inputs
        inputs.subject = Subject(time: at(7, 40).adding(minutes: away), grams: 30)

        let working = try calculate(inputs)

        #expect(assumed(working).count == (isAssumed ? 1 : 0))
        // The assumption adds no meal coverage (14.3).
        #expect(working.coverage?.units == Tenths(raw: 60))
    }

    /// The loader passes events to 45 minutes after the reference instant, so an intake recorded
    /// later for a time near the bolus is seen at the next call (14.5).
    @Test func aLaterIntakeWithin45MinutesRemovesItAtTheNextCall() throws {
        var inputs = Self.inputs
        inputs.reference = at(8, 0)
        #expect(assumed(try calculate(inputs)).count == 1)

        inputs.carbohydrate = [intake(2, 35, at(8, 20))]
        let working = try calculate(inputs)

        #expect(working.uncovered.items.isEmpty)
    }

    @Test(arguments: [(7, 0, true), (9, 0, true), (6, 59, false), (9, 1, false)])
    func theWindowHoldsBothItsEnds(hour: Int, minute: Int, isAssumed: Bool) throws {
        var inputs = Self.inputs
        inputs.reference = at(10, 0)
        inputs.boluses = [bolus(1, 6, at(hour, minute))]
        #expect(assumed(try calculate(inputs)).count == (isAssumed ? 1 : 0))
    }

    /// 07:40 UTC is 13:10 where the bolus was recorded, outside the window, and 02:10 UTC is
    /// 07:40 there, inside it.
    @Test func theWindowIsJudgedOnTheBolusesOwnStoredOffset() throws {
        var inputs = Self.inputs
        inputs.boluses = [bolus(1, 6, LocalInstant(at(7, 40).instant, utcOffsetMinutes: 330))]
        #expect(try calculate(inputs).uncovered.items.isEmpty)

        inputs.reference = at(4, 0)
        inputs.boluses = [bolus(1, 6, at(7, 40, offset: 330))]
        #expect(assumed(try calculate(inputs)).count == 1)
    }

    @Test(arguments: [(23, 30, true), (0, 20, true), (22, 0, true), (1, 0, true), (21, 59, false), (1, 1, false), (12, 0, false)])
    func aWindowWhoseEndIsEarlierThanItsStartRunsThroughMidnight(hour: Int, minute: Int, isAssumed: Bool) throws {
        var inputs = Self.inputs
        inputs.settings.usualMeal = UsualMeal(startMinute: 22 * 60, endMinute: 60, grams: 40)
        let time = at(hour, minute)
        inputs.reference = time.adding(minutes: 30)
        inputs.boluses = [bolus(1, 6, time)]
        #expect(assumed(try calculate(inputs)).count == (isAssumed ? 1 : 0))
    }

    @Test func aBolusThatNoLongerCountsIsNotCovered() throws {
        var inputs = Self.inputs
        inputs.reference = at(13, 40)   // 360 minutes after the bolus
        let working = try calculate(inputs)
        #expect(working.uncovered.items.isEmpty)
        #expect(working.remaining.items.isEmpty)
    }
}

/// What holds for every input (dosing 1.5, 7.1; decision 2), and the rule's version (9.6).
struct DoseRuleTests {
    // MARK: Properties

    @Test(arguments: 0..<200)
    func forSeededRandomInputsTheWorkingIsRepeatableSumsAndIgnoresOrder(seed: Int) throws {
        var random = SeededRandom(seed: UInt64(seed))
        let inputs = DoseInputs.random(&random)
        let working = try #require(DoseCalculator.calculate(inputs))

        // The same inputs give the same working (1.5).
        #expect(DoseCalculator.calculate(inputs) == working)

        // The five terms sum to `sum`, and the floor and the rounding follow from it (7.1, 1.2).
        let units = terms(working)
        #expect(working.sum.raw == units[0] - units[1] + units[2] - units[3] + units[4])
        #expect(working.result == max(working.sum, .zero))
        #expect(working.removed == working.result - working.sum)
        #expect(working.suggested == wholeUnits(working.result))

        // The order of the events changes nothing.
        var shuffled = inputs
        shuffled.boluses.shuffle(using: &random)
        shuffled.carbohydrate.shuffle(using: &random)
        shuffled.activities.shuffle(using: &random)
        #expect(DoseCalculator.calculate(shuffled) == working)
    }

    /// A meal dosed for in full and on time cancels exactly (decision 2).
    @Test(arguments: [1, 4, 7, 12, 60])
    func anIntakeNeedingWholeUnitsWithThatBolusAtItsTimeCancelsAtEveryMinute(units: Int) throws {
        let time = at(12, 0)
        for minute in 0...360 {
            let inputs = DoseInputs(
                subject: nil, reference: time.adding(minutes: Double(minute)), settings: DoseSettings(),
                boluses: [bolus(1, units, time)], carbohydrate: [intake(2, units * 10, time)]
            )
            let working = try #require(DoseCalculator.calculate(inputs))
            #expect(working.remaining.units == working.uncovered.units, "\(minute)")
            #expect(working.sum == .zero, "\(minute)")
        }
    }

    // MARK: The rule's version

    /// Inputs whose working is kept beside the tests, one file each.
    static let golden: [String: DoseInputs] = [
        "worked-table": DoseFixture.worked,
        "correction": DoseFixture.correction(),
        "nothing-set": DoseFixture.plain,
        "floor": {
            var inputs = DoseFixture.correction(glucose: 40)
            inputs.subject = Subject(time: inputs.reference, grams: 5)
            inputs.boluses = [bolus(1, 3, inputs.reference.adding(minutes: -20))]
            return inputs
        }(),
        "usual-meal": DoseInputs(
            subject: Subject(id: id(9), time: at(12, 30), grams: 45), reference: at(12, 30),
            settings: DoseSettings(
                ratios: [.lunch: Tenths(raw: 80)], sensitivities: [.lunch: Tenths(raw: 22)], target: Tenths(raw: 55),
                reductions: ["cycle": 15, "walk": 5], lookbackHours: 24,
                usualMeal: UsualMeal(startMinute: 420, endMinute: 540, grams: 40)
            ),
            glucose: reading(112, at(12, 21), .bgl, seq: 42),
            boluses: [bolus(1, 6, at(7, 40)), bolus(2, 2, at(10, 15))],
            carbohydrate: [intake(9, 45, at(12, 30)), intake(3, 25, at(11, 0)), intake(4, 0, at(11, 30))],
            activities: [activity(5, "cycle", at(6, 45, offset: 60)), activity(6, "walk", at(11, 50))]
        ),
    ]

    private static let directory = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "Golden/v\(DoseRule.version)", directoryHint: .isDirectory)

    private static let instruction: Comment = """
        The dose rule gives a different working for the same inputs. If that is meant, raise DoseRule.version and \
        write the new version's files: DOSING_WRITE_GOLDEN=1 swift test --filter DoseRuleTests
        """

    private struct Golden: Codable {
        var inputs: DoseInputs
        var working: DoseWorking?
    }

    @Test func theRuleGivesTheWorkingKeptForItsVersion() throws {
        if ProcessInfo.processInfo.environment["DOSING_WRITE_GOLDEN"] != nil {
            try writeMissing()
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
        #expect(Set(files.map { $0.deletingPathExtension().lastPathComponent }) == Set(Self.golden.keys), Self.instruction)

        for file in files {
            let golden = try DoseRule.decoder.decode(Golden.self, from: Data(contentsOf: file))
            let working = DoseCalculator.calculate(golden.inputs)
            #expect(working == golden.working, Self.instruction)
            #expect(try working?.json() == golden.working?.json(), Self.instruction)
            #expect(golden.working?.ruleVersion == DoseRule.version)
        }
    }

    @Test func theWorkedTableIsAmongTheGoldenFiles() throws {
        let file = Self.directory.appending(path: "worked-table.json")
        let golden = try DoseRule.decoder.decode(Golden.self, from: Data(contentsOf: file))
        #expect(golden.inputs == DoseFixture.worked)
        #expect(golden.working?.suggested == 11)
    }

    @Test func aWorkingIsTheSameTextEachTimeAndReadsBackEqual() throws {
        let working = try #require(DoseCalculator.calculate(Self.golden["usual-meal"] ?? DoseFixture.worked))
        let json = try working.json()
        #expect(try working.json() == json)
        #expect(try DoseWorking(json: json) == working)
        #expect(json.hasPrefix(#"{"correction":{"absent":[],"band":"lunch""#))
    }

    /// Writes the files this version does not have. A file that exists is never written over:
    /// a changed rule takes a new version, and the old version's files stay as they are.
    private func writeMissing() throws {
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let encoder = DoseRule.encoder
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        for (name, inputs) in Self.golden {
            let file = Self.directory.appending(path: "\(name).json")
            guard !FileManager.default.fileExists(atPath: file.path) else { continue }
            try encoder.encode(Golden(inputs: inputs, working: DoseCalculator.calculate(inputs))).write(to: file)
        }
    }
}

// MARK: - Seeded random inputs

/// SplitMix64: the same seed gives the same inputs in every run.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0x1234_5678
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension DoseInputs {
    /// Inputs of every shape: with and without a subject, each setting set or not, and events
    /// spread over the windows the loader reads, some at the same time as others.
    static func random(_ random: inout SeededRandom) -> DoseInputs {
        let offsets = [0, 60, -300, 330]
        let reference = LocalInstant(midnight + Double(Int.random(in: 0..<2880, using: &random)) * 60, utcOffsetMinutes: offsets.randomElement(using: &random) ?? 0)
        func time(_ range: ClosedRange<Int>, _ random: inout SeededRandom) -> LocalInstant {
            // Whole five minutes, so that some events share a time.
            LocalInstant(reference.instant - Double(Int.random(in: range, using: &random) / 5 * 5) * 60, utcOffsetMinutes: offsets.randomElement(using: &random) ?? 0)
        }
        func tenths(_ range: ClosedRange<Int>, _ random: inout SeededRandom) -> Tenths? {
            Bool.random(using: &random) ? Tenths(raw: Int.random(in: range, using: &random)) : nil
        }
        let kinds = ["swim", "water polo", "cycle", "run", "walk", "gym", "other"]

        var settings = DoseSettings(target: tenths(40...100, &random), lookbackHours: Int.random(in: 1...72, using: &random))
        for band in Band.allCases {
            settings.ratios[band] = tenths(10...600, &random)
            settings.sensitivities[band] = tenths(1...200, &random)
        }
        for kind in kinds where Bool.random(using: &random) {
            settings.reductions[kind] = Int.random(in: 0...100, using: &random)
        }
        if Bool.random(using: &random) {
            settings.usualMeal = UsualMeal(
                startMinute: Int.random(in: 0...1439, using: &random), endMinute: Int.random(in: 0...1439, using: &random),
                grams: Int.random(in: 1...999, using: &random)
            )
        }

        var next = 0
        func identity() -> UUID {
            next += 1
            return id(next)
        }
        let carbohydrate = (0..<Int.random(in: 0...6, using: &random)).map { _ in
            CarbohydrateEvent(
                id: identity(), kind: Bool.random(using: &random) ? .meal : .intake, time: time(-45...405, &random),
                grams: Int.random(in: 0...9, using: &random) == 0 ? nil : Int.random(in: 0...150, using: &random)
            )
        }
        var subject: Subject?
        switch Int.random(in: 0...2, using: &random) {
        case 0: subject = nil
        case 1: subject = Subject(time: time(0...120, &random), grams: Int.random(in: 0...999, using: &random))
        default: subject = carbohydrate.first.map { Subject(id: $0.id, time: $0.time, grams: $0.grams ?? 20) }
        }
        return DoseInputs(
            subject: subject, reference: reference, settings: settings,
            glucose: Bool.random(using: &random)
                ? GlucoseReading(
                    seq: 1, value: Tenths(raw: Int.random(in: 10...300, using: &random)),
                    time: reference.instant - Double(Int.random(in: -5...40, using: &random)) * 60,
                    provenance: Bool.random(using: &random) ? .cgm : .bgl
                ) : nil,
            boluses: (0..<Int.random(in: 0...6, using: &random)).map { _ in
                Bolus(id: identity(), time: time(-45...405, &random), units: Int.random(in: 1...60, using: &random))
            },
            carbohydrate: carbohydrate,
            activities: (0..<Int.random(in: 0...5, using: &random)).map { _ in
                Activity(id: identity(), kind: kinds.randomElement(using: &random) ?? "walk", time: time(0...(73 * 60), &random))
            }
        )
    }
}
