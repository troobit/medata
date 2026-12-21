import Foundation

// The whole dose rule (dosing sections 1 to 5 and 14; 7.10, 7.11; 9.6). `calculate` reads only
// its argument, and every window, exclusion and rounding is applied in this file.

// MARK: - Inputs

/// Everything a suggested dose is worked out from. The loader passes supersets of the events.
public struct DoseInputs: Equatable, Codable, Sendable {
    /// The meal or intake the dose is for; nil for a correction (1.3).
    public var subject: Subject?
    /// The reference instant.
    public var reference: LocalInstant
    public var settings: DoseSettings
    /// Current glucose at the reference instant, of any age.
    public var glucose: GlucoseReading?
    /// Bolus doses; basal doses are never passed in (5.3).
    public var boluses: [Bolus]
    /// Stored meals and intakes.
    public var carbohydrate: [CarbohydrateEvent]
    public var activities: [Activity]

    public init(
        subject: Subject?, reference: LocalInstant, settings: DoseSettings, glucose: GlucoseReading? = nil,
        boluses: [Bolus] = [], carbohydrate: [CarbohydrateEvent] = [], activities: [Activity] = []
    ) {
        self.subject = subject
        self.reference = reference
        self.settings = settings
        self.glucose = glucose
        self.boluses = boluses
        self.carbohydrate = carbohydrate
        self.activities = activities
    }
}

public struct Subject: Equatable, Codable, Sendable {
    /// Nil until the meal or intake is stored.
    public var id: UUID?
    public var time: LocalInstant
    /// Nil where the carbohydrate total is absent.
    public var grams: Int?

    public init(id: UUID? = nil, time: LocalInstant, grams: Int?) {
        self.id = id
        self.time = time
        self.grams = grams
    }
}

public struct GlucoseReading: Equatable, Codable, Sendable {
    public enum Provenance: String, Codable, Sendable {
        case cgm, bgl
    }

    /// The reading's identity in the `reading` table.
    public var seq: Int64
    /// mmol/L.
    public var value: Tenths
    public var time: Date
    public var provenance: Provenance

    public init(seq: Int64, value: Tenths, time: Date, provenance: Provenance) {
        self.seq = seq
        self.value = value
        self.time = time
        self.provenance = provenance
    }
}

public struct Bolus: Equatable, Codable, Sendable {
    public var id: UUID
    public var time: LocalInstant
    public var units: Int

    public init(id: UUID, time: LocalInstant, units: Int) {
        self.id = id
        self.time = time
        self.units = units
    }
}

public struct CarbohydrateEvent: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case meal, intake
    }

    public var id: UUID
    public var kind: Kind
    public var time: LocalInstant
    /// The displayed carbohydrate total; nil where the meal has none.
    public var grams: Int?

    public init(id: UUID, kind: Kind, time: LocalInstant, grams: Int?) {
        self.id = id
        self.kind = kind
        self.time = time
        self.grams = grams
    }
}

public struct Activity: Equatable, Codable, Sendable {
    public var id: UUID
    /// The kind as stored (records 7.1).
    public var kind: String
    /// When it ended (records 7.4).
    public var time: LocalInstant

    public init(id: UUID, kind: String, time: LocalInstant) {
        self.id = id
        self.kind = kind
        self.time = time
    }
}

// MARK: - Working

/// A suggested dose with everything behind it. It is the calculation's only output: the pill
/// shows `suggested`, the working sheet renders it and a snapshot stores it. The five `units` are
/// the values that were added, so the lines always sum to `result` (7.1).
public struct DoseWorking: Equatable, Codable, Sendable {
    public struct Coverage: Equatable, Codable, Sendable {
        public var grams: Int
        public var band: Band
        public var ratio: Tenths
        public var ratioIsDefault: Bool
        public var units: Tenths
    }

    public struct Reduction: Equatable, Codable, Sendable {
        public var percent: Int
        public var lookbackHours: Int
        /// The activities in the lookback whose kind has `percent`; none where it is 0.
        public var activities: [Activity]
        public var units: Tenths
    }

    public struct Correction: Equatable, Codable, Sendable {
        /// The reading used; nil where none meets 4.1.
        public var reading: GlucoseReading?
        public var target: Tenths?
        public var band: Band
        public var sensitivity: Tenths?
        public var absent: [AbsentInput]
        public var units: Tenths
    }

    public struct RemainingItem: Equatable, Codable, Sendable {
        public var bolus: UUID
        public var units: Int
        public var time: LocalInstant
        public var fraction: Double
    }

    public struct Remaining: Equatable, Codable, Sendable {
        public var items: [RemainingItem]
        public var units: Tenths
    }

    public struct Uncovered: Equatable, Codable, Sendable {
        public var items: [UncoveredItem]
        public var units: Tenths
    }

    /// A stored meal or intake above 0 g with no bolus within 45 minutes of it (7.11).
    public struct Unbolused: Equatable, Codable, Sendable {
        public var id: UUID
        public var grams: Int
        public var time: LocalInstant
    }

    public var ruleVersion: Int
    public var subject: Subject?
    public var reference: LocalInstant
    /// Nil for a correction.
    public var coverage: Coverage?
    public var reduction: Reduction
    public var correction: Correction
    public var remaining: Remaining
    public var uncovered: Uncovered
    public var unbolused: [Unbolused]
    /// The five terms added, before the floor.
    public var sum: Tenths
    /// What the floor at 0 U removed; 0 unless it applied (7.5).
    public var removed: Tenths
    public var result: Tenths
    /// Whole units, not capped (7.8).
    public var suggested: Int
}

/// One meal or intake behind carbohydrate not yet covered (5.4).
public struct UncoveredItem: Equatable, Codable, Sendable {
    public enum Source: Equatable, Codable, Sendable {
        case stored(UUID)
        /// The usual meal, assumed for a bolus with no food recorded (14.2).
        case assumed(bolus: UUID, units: Int, time: LocalInstant)
    }

    public var source: Source
    public var grams: Int
    public var time: LocalInstant
    public var band: Band
    public var ratio: Tenths
    public var ratioIsDefault: Bool
    public var reductionPercent: Int
    /// The units it needed: its coverage less its own reduction.
    public var needed: Tenths
    public var fraction: Double
}

public enum AbsentInput: String, Codable, Sendable {
    case target, sensitivity, reading
}

extension DoseWorking {
    /// The working as a snapshot stores it. Keys are sorted, so the same working is the same text.
    public func json() throws -> String {
        String(decoding: try DoseRule.encoder.encode(self), as: UTF8.self)
    }

    public init(json: String) throws {
        self = try DoseRule.decoder.decode(DoseWorking.self, from: Data(json.utf8))
    }
}

// MARK: - The rule

public enum DoseRule {
    /// Identifies the rule of sections 1 to 5 and is written into every working (9.6). Any change
    /// to what `calculate` returns for the same inputs raises it; the golden test fails until then.
    public static let version = 1

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}

public enum DoseCalculator {
    /// Minutes either side, both ends included, within which a bolus and food belong together
    /// (7.11, 14.2).
    static let pairing = 45.0
    /// Minutes before the reference instant a reading may be and still be used (4.1).
    static let readingAge = 30.0

    /// The suggested dose for `inputs`; nil only where there is a subject and its total is absent
    /// (1.3). Nothing but the argument is read: no clock, database, locale or earlier result
    /// (1.5 to 1.7, 5.7). No allowance is made for records that may be incomplete (decision Q44).
    public static func calculate(_ inputs: DoseInputs) -> DoseWorking? {
        let reference = inputs.reference, settings = inputs.settings
        // The same events in any order give the same working.
        let boluses = inputs.boluses.sorted(by: order(\.time, \.id))
        let carbohydrate = inputs.carbohydrate.sorted(by: order(\.time, \.id))

        // 0, 1: meal coverage.
        var coverage: DoseWorking.Coverage?
        if let subject = inputs.subject {
            guard let grams = subject.grams else { return nil }
            coverage = Self.coverage(grams: grams, at: subject.time, settings)
        }

        // 2: glucose correction.
        let correction = Self.correction(inputs.glucose, at: reference, settings)

        // 3: activity reduction, once, on meal coverage or on a positive correction.
        let active = activity(inputs.activities, at: reference, settings)
        let base = coverage?.units ?? max(correction.units, .zero)
        let reduction = DoseWorking.Reduction(
            percent: active.percent, lookbackHours: settings.lookbackHours, activities: active.kept,
            units: Tenths(raw: roundedQuotient(base.raw * active.percent, 100))
        )

        // 4: insulin remaining.
        let counted = boluses.filter { acts($0.time, at: reference) }
        let remainingItems = counted.map { bolus in
            DoseWorking.RemainingItem(
                bolus: bolus.id, units: bolus.units, time: bolus.time,
                fraction: InsulinCurve.fractionRemaining(minutes: minutes(from: bolus.time, to: reference))
            )
        }
        let remaining = DoseWorking.Remaining(
            items: remainingItems, units: tenths(remainingItems.reduce(0) { $0 + Double($1.units) * $1.fraction })
        )

        // 5: the usual meal, assumed for each counted bolus in its window with no food near it.
        var assumed: [(source: UncoveredItem.Source, grams: Int, time: LocalInstant)] = []
        if let usual = settings.usualMeal {
            let food = carbohydrate.map(\.time) + (inputs.subject.map { [$0.time] } ?? [])
            // Judged on the bolus's own stored offset.
            for bolus in counted where usual.holds(minuteOfDay: bolus.time.minuteOfDay) {
                guard !food.contains(where: { paired($0, bolus.time) }) else { continue }
                assumed.append((.assumed(bolus: bolus.id, units: bolus.units, time: bolus.time), usual.grams, bolus.time))
            }
        }

        // 6: carbohydrate not yet covered. Each one's need is steps 1 and 3 at its own time.
        let stored = carbohydrate.filter { event in
            event.id != inputs.subject?.id && (event.grams ?? 0) > 0 && acts(event.time, at: reference)
        }
        let eaten = stored.map { (source: UncoveredItem.Source.stored($0.id), grams: $0.grams ?? 0, time: $0.time) } + assumed
        let uncoveredItems = eaten.sorted(by: order(\.time, \.grams)).map { item in
            let covered = Self.coverage(grams: item.grams, at: item.time, settings)
            let percent = activity(inputs.activities, at: item.time, settings).percent
            return UncoveredItem(
                source: item.source, grams: item.grams, time: item.time, band: covered.band, ratio: covered.ratio,
                ratioIsDefault: covered.ratioIsDefault, reductionPercent: percent,
                needed: covered.units - Tenths(raw: roundedQuotient(covered.units.raw * percent, 100)),
                fraction: InsulinCurve.fractionRemaining(minutes: minutes(from: item.time, to: reference))
            )
        }
        let uncovered = DoseWorking.Uncovered(
            items: uncoveredItems, units: tenths(uncoveredItems.reduce(0) { $0 + Double($1.needed.raw) / 10 * $1.fraction })
        )

        // 7: stored food with no bolus recorded near it. Nothing is assumed for it.
        let unbolused = stored.filter { event in !boluses.contains { paired($0.time, event.time) } }
            .map { DoseWorking.Unbolused(id: $0.id, grams: $0.grams ?? 0, time: $0.time) }

        // 8: the five terms added, then the floor, then whole units. Nothing is limited before here.
        let sum = (coverage?.units ?? .zero) - reduction.units + correction.units - remaining.units + uncovered.units
        let result = max(sum, .zero)
        return DoseWorking(
            ruleVersion: DoseRule.version, subject: inputs.subject, reference: reference, coverage: coverage,
            reduction: reduction, correction: correction, remaining: remaining, uncovered: uncovered,
            unbolused: unbolused, sum: sum, removed: result - sum, result: result, suggested: wholeUnits(result)
        )
    }

    // MARK: Terms

    /// Grams at the ratio of the band of `time`; a ratio the user has not set is the band's default (2.2 to 2.4).
    private static func coverage(grams: Int, at time: LocalInstant, _ settings: DoseSettings) -> DoseWorking.Coverage {
        let band = Band(time)
        let set = settings.ratios[band]
        let ratio = set ?? Band.defaultRatio[band] ?? Tenths(raw: 100)
        return DoseWorking.Coverage(
            grams: grams, band: band, ratio: ratio, ratioIsDefault: set == nil,
            units: Tenths(raw: roundedQuotient(grams * 100, ratio.raw))
        )
    }

    /// The reading less the target, over the sensitivity of the band of `reference`. Each of the
    /// three that is missing is named and the term is then 0 (4.1 to 4.4, 1.4).
    private static func correction(
        _ glucose: GlucoseReading?, at reference: LocalInstant, _ settings: DoseSettings
    ) -> DoseWorking.Correction {
        let band = Band(reference)
        let sensitivity = settings.sensitivities[band]
        let reading = glucose.flatMap { reading in
            (0...readingAge).contains(reference.instant.timeIntervalSince(reading.time) / 60) ? reading : nil
        }
        var correction = DoseWorking.Correction(
            reading: reading, target: settings.target, band: band, sensitivity: sensitivity, absent: [], units: .zero
        )
        if settings.target == nil { correction.absent.append(.target) }
        if sensitivity == nil { correction.absent.append(.sensitivity) }
        if reading == nil { correction.absent.append(.reading) }
        if let reading, let target = settings.target, let sensitivity {
            correction.units = Tenths(raw: roundedQuotient((reading.value.raw - target.raw) * 10, sensitivity.raw))
        }
        return correction
    }

    /// The greatest reduction among the kinds of the activities timed from the lookback before
    /// `reference` to `reference`, both ends included, and the activities whose kind has it (3.2).
    private static func activity(
        _ activities: [Activity], at reference: LocalInstant, _ settings: DoseSettings
    ) -> (percent: Int, kept: [Activity]) {
        let lookback = Double(settings.lookbackHours) * 60
        let recent = activities.filter { (0...lookback).contains(minutes(from: $0.time, to: reference)) }
        let percent = recent.map { settings.reductions[$0.kind] ?? 0 }.max() ?? 0
        guard percent > 0 else { return (0, []) }
        return (percent, recent.filter { settings.reductions[$0.kind] == percent }.sorted(by: order(\.time, \.id)))
    }

    // MARK: Time

    private static func minutes(from earlier: LocalInstant, to later: LocalInstant) -> Double {
        later.instant.timeIntervalSince(earlier.instant) / 60
    }

    /// Whether a bolus, meal or intake at `time` still acts at `reference`: at or before it and
    /// less than the curve's duration before it (5.3, 5.4).
    private static func acts(_ time: LocalInstant, at reference: LocalInstant) -> Bool {
        let age = minutes(from: time, to: reference)
        return age >= 0 && age < InsulinCurve.duration
    }

    private static func paired(_ a: LocalInstant, _ b: LocalInstant) -> Bool {
        abs(minutes(from: a, to: b)) <= pairing
    }

    /// By time, then by a second value so that equal times always fall the same way.
    private static func order<T, Tie: Comparable>(
        _ time: KeyPath<T, LocalInstant>, _ tie: KeyPath<T, Tie>
    ) -> (T, T) -> Bool {
        { a, b in
            let (first, second) = (a[keyPath: time].instant, b[keyPath: time].instant)
            return first != second ? first < second : a[keyPath: tie] < b[keyPath: tie]
        }
    }
}
