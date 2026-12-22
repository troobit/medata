import Foundation
import Records

// The whole dose rule (dosing sections 1 to 5 and 14; 7.10, 7.11). What it reads and what it gives
// are values; the loader passes more events than it needs, and every window, exclusion and
// rounding is applied here.

// MARK: - Inputs

/// Everything a suggested dose is worked out from.
public struct DoseInputs: Equatable, Codable, Sendable {
    /// Nil for a correction (1.3).
    public var subject: Subject?
    public var reference: LocalInstant
    public var settings: DoseSettings
    /// Current glucose at the reference instant, of any age.
    public var glucose: GlucoseReading?
    public var boluses: [Bolus]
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

/// The meal or intake a suggested dose is for.
public struct Subject: Equatable, Codable, Sendable {
    /// Leaves the subject out of the other meals and intakes, so it is not counted twice. Nil where
    /// it is not stored and has no identity yet.
    public var id: UUID?
    public var time: LocalInstant
    /// Nil where the total is absent, which gives no suggested dose (1.3).
    public var grams: Int?

    public init(id: UUID?, time: LocalInstant, grams: Int?) {
        self.id = id
        self.time = time
        self.grams = grams
    }
}

/// The glucose reading a correction is worked out from.
public struct GlucoseReading: Equatable, Codable, Sendable {
    public enum Provenance: String, Codable, Sendable {
        case cgm, bgl
    }

    /// The stored reading's identity.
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

/// A recorded bolus. Basal doses are not in the calculation (5.3).
public struct Bolus: Equatable, Codable, Sendable {
    public var id: UUID
    public var time: LocalInstant
    public var units: Int

    public init(id: UUID, time: LocalInstant, units: Int) {
        self.id = id
        self.time = time
        self.units = units
    }

    /// Nil for a basal dose and for any other record.
    public init?(_ event: Event) {
        guard event.type == .insulin, event.kind == InsulinKind.bolus.rawValue, let units = event.value else { return nil }
        self.init(id: event.id, time: LocalInstant(of: event), units: Int(units))
    }
}

/// A recorded meal or intake.
public struct CarbohydrateEvent: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case meal, intake
    }

    public var id: UUID
    public var kind: Kind
    public var time: LocalInstant
    /// Nil where the meal has no total.
    public var grams: Int?

    public init(id: UUID, kind: Kind, time: LocalInstant, grams: Int?) {
        self.id = id
        self.kind = kind
        self.time = time
        self.grams = grams
    }

    /// Nil for a record that is neither.
    init?(_ event: Event) {
        let kind: Kind
        switch event.type {
        case .meal: kind = .meal
        case .intake: kind = .intake
        default: return nil
        }
        self.init(id: event.id, kind: kind, time: LocalInstant(of: event), grams: event.value.map { Int($0) })
    }
}

/// A recorded activity; its time is when it ended.
public struct Activity: Equatable, Codable, Sendable {
    public var id: UUID
    public var kind: ActivityKind
    public var time: LocalInstant

    public init(id: UUID, kind: ActivityKind, time: LocalInstant) {
        self.id = id
        self.kind = kind
        self.time = time
    }

    /// Nil for any other record, and for a kind this build does not know, which has no reduction.
    init?(_ event: Event) {
        guard event.type == .activity, let kind = event.kind.flatMap(ActivityKind.init(rawValue:)) else { return nil }
        self.init(id: event.id, kind: kind, time: LocalInstant(of: event))
    }
}

// MARK: - Working

/// An input the glucose correction had none of (4.4).
public enum AbsentInput: String, Codable, Sendable {
    case target, sensitivity, reading
}

/// A suggested dose with everything it was worked out from: what the pill shows, the working sheet
/// draws and a snapshot keeps. The five `units` are the values that were added (7.1).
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
        /// The activities whose kind has the percentage; none where it is 0.
        public var activities: [Activity]
        public var units: Tenths
    }

    public struct Correction: Equatable, Codable, Sendable {
        public var reading: GlucoseReading?
        public var target: Tenths?
        public var band: Band
        public var sensitivity: Tenths?
        public var absent: [AbsentInput]
        public var units: Tenths
    }

    public struct Remaining: Equatable, Codable, Sendable {
        /// Oldest first.
        public var items: [RemainingItem]
        public var units: Tenths
    }

    public struct RemainingItem: Equatable, Codable, Sendable {
        public var id: UUID
        public var units: Int
        public var time: LocalInstant
        public var fraction: Double
    }

    public struct Uncovered: Equatable, Codable, Sendable {
        /// Oldest first.
        public var items: [UncoveredItem]
        public var units: Tenths
    }

    public struct UncoveredItem: Equatable, Codable, Sendable {
        public enum Source: Equatable, Codable, Sendable {
            /// A stored meal or intake.
            case stored(id: UUID)
            /// The usual meal, assumed for this bolus (14.2).
            case assumed(bolus: UUID, units: Int, time: LocalInstant)
        }

        public var source: Source
        public var grams: Int
        public var time: LocalInstant
        public var band: Band
        public var ratio: Tenths
        public var ratioIsDefault: Bool
        public var reductionPercent: Int
        /// The units it needed: its own coverage less its own reduction.
        public var needed: Tenths
        public var fraction: Double
    }

    /// A stored meal or intake with no bolus beside it (7.11).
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
    /// What the floor took away; 0 unless it applied (7.5).
    public var removed: Tenths
    public var result: Tenths
    /// Whole units, not capped.
    public var suggested: Int
}

// MARK: - The rule

public enum DoseRule {
    /// Names the rule below. Any change to what `calculate` returns for the same inputs raises it (9.6).
    public static let version = 1
}

public enum DoseCalculator {
    /// How long after its time a bolus acts and carbohydrate counts, from the curve (5.3, 5.4).
    static let duration = milliseconds(minutes: Int64(InsulinCurve.duration))
    /// How old the reading may be (4.1).
    private static let readingAge = milliseconds(minutes: 30)
    /// Within this of each other, either side and inclusive, a bolus and a meal go together (7.11, 14.2).
    static let beside = milliseconds(minutes: 45)

    /// The suggested dose with its working. Nil only where there is a subject and its total is
    /// absent (1.3). Reads nothing but `inputs` (1.5, 1.6, 5.7).
    public static func calculate(_ inputs: DoseInputs) -> DoseWorking? {
        let (subject, reference, settings) = (inputs.subject, inputs.reference, inputs.settings)
        if let subject, subject.grams == nil { return nil }
        // In one order, so the order the events came in changes nothing (1.5).
        let boluses = ordered(inputs.boluses) { ($0.time, $0.id) }
        let activities = ordered(inputs.activities) { ($0.time, $0.id) }
        let others = ordered(inputs.carbohydrate) { ($0.time, $0.id) }.filter { $0.id != subject?.id }

        // 1. Meal coverage (2.3).
        let coverage = subject.flatMap { subject in
            subject.grams.map { self.coverage(grams: $0, at: subject.time, settings) }
        }

        // 2. Glucose correction (4.1–4.4).
        let correction = correction(inputs.glucose, at: reference, settings)

        // 3. Activity reduction, once, of the coverage or of a correction's positive term (3.2, 3.4).
        let base = coverage?.units ?? max(correction.units, Tenths(raw: 0))
        let reduction = reduction(of: base, at: reference, activities, settings)

        // 4. Insulin remaining (5.3, 5.4).
        let remaining = boluses.compactMap { bolus in
            fraction(of: bolus.time, at: reference).map {
                DoseWorking.RemainingItem(id: bolus.id, units: bolus.units, time: bolus.time, fraction: $0)
            }
        }

        // 5. The usual meal, assumed for each of those boluses in its window with no food recorded
        // beside it (14.2). It exists only in this call (14.3, 14.5).
        let foodTimes = others.map(\.time) + (subject.map { [$0.time] } ?? [])
        let assumed = settings.usualMeal.map { meal in
            remaining.filter { bolus in
                meal.contains(minuteOfDay: bolus.time.minuteOfDay) && !foodTimes.contains { isBeside($0, bolus.time) }
            }.map { bolus in
                Eaten(source: .assumed(bolus: bolus.id, units: bolus.units, time: bolus.time), grams: meal.grams, time: bolus.time)
            }
        } ?? []

        // 6. Carbohydrate not yet covered (5.4, 5.5): what each needed, on the same curve.
        let stored = others.compactMap { event in
            event.grams.map { Eaten(source: .stored(id: event.id), grams: $0, time: event.time) }
        }
        let uncovered = (stored + assumed).sorted { $0.time.instant < $1.time.instant }.compactMap { eaten -> DoseWorking.UncoveredItem? in
            guard eaten.grams > 0, let fraction = fraction(of: eaten.time, at: reference) else { return nil }
            let need = self.coverage(grams: eaten.grams, at: eaten.time, settings)
            let less = self.reduction(of: need.units, at: eaten.time, activities, settings)
            return DoseWorking.UncoveredItem(
                source: eaten.source, grams: eaten.grams, time: eaten.time, band: need.band, ratio: need.ratio,
                ratioIsDefault: need.ratioIsDefault, reductionPercent: less.percent,
                needed: Tenths(raw: need.units.raw - less.units.raw), fraction: fraction
            )
        }

        // 7. The stored ones with no bolus beside them (7.11).
        let unbolused = uncovered.compactMap { item -> DoseWorking.Unbolused? in
            guard case .stored(let id) = item.source, !boluses.contains(where: { isBeside($0.time, item.time) }) else { return nil }
            return DoseWorking.Unbolused(id: id, grams: item.grams, time: item.time)
        }

        // 8. The five added, then the one floor and the one rounding to whole units (1.2).
        let remainingUnits = tenths(remaining.reduce(0) { $0 + Double($1.units) * $1.fraction })
        let uncoveredUnits = tenths(uncovered.reduce(0) { $0 + Double($1.needed.raw) / 10 * $1.fraction })
        let sum = (coverage?.units.raw ?? 0) - reduction.units.raw + correction.units.raw - remainingUnits.raw + uncoveredUnits.raw
        let result = Tenths(raw: max(sum, 0))

        return DoseWorking(
            ruleVersion: DoseRule.version, subject: subject, reference: reference, coverage: coverage, reduction: reduction,
            correction: correction, remaining: DoseWorking.Remaining(items: remaining, units: remainingUnits),
            uncovered: DoseWorking.Uncovered(items: uncovered, units: uncoveredUnits), unbolused: unbolused,
            sum: Tenths(raw: sum), removed: Tenths(raw: result.raw - sum), result: result, suggested: wholeUnits(result)
        )
    }

    /// A meal or intake that counts in the uncovered sum, stored or assumed.
    private struct Eaten {
        let source: DoseWorking.UncoveredItem.Source
        let grams: Int
        let time: LocalInstant
    }

    // MARK: Terms

    private static func coverage(grams: Int, at time: LocalInstant, _ settings: DoseSettings) -> DoseWorking.Coverage {
        let band = Band(time)
        let ratio = settings.ratios[band]
        let used = ratio ?? band.defaultRatio
        return DoseWorking.Coverage(
            grams: grams, band: band, ratio: used, ratioIsDefault: ratio == nil, units: Tenths(raw: roundedQuotient(grams * 100, used.raw))
        )
    }

    private static func correction(_ glucose: GlucoseReading?, at reference: LocalInstant, _ settings: DoseSettings) -> DoseWorking.Correction {
        let band = Band(reference)
        let reading = glucose.flatMap { 0...readingAge ~= age(of: $0.time, at: reference) ? $0 : nil }
        let (target, sensitivity) = (settings.target, settings.sensitivities[band])

        var absent: [AbsentInput] = []
        if target == nil { absent.append(.target) }
        if sensitivity == nil { absent.append(.sensitivity) }
        if reading == nil { absent.append(.reading) }

        var units = Tenths(raw: 0)
        if let reading, let target, let sensitivity {
            units = Tenths(raw: roundedQuotient((reading.value.raw - target.raw) * 10, sensitivity.raw))
        }
        return DoseWorking.Correction(reading: reading, target: target, band: band, sensitivity: sensitivity, absent: absent, units: units)
    }

    /// The greatest reduction among the kinds of the activities in the lookback before `time`, both
    /// its ends included, as units of `base` (3.2).
    private static func reduction(
        of base: Tenths, at time: LocalInstant, _ activities: [Activity], _ settings: DoseSettings
    ) -> DoseWorking.Reduction {
        let lookback = 0...milliseconds(minutes: Int64(settings.lookbackHours) * 60)
        let recent = activities.filter { lookback ~= age(of: $0.time.instant, at: time) }
        let percent = recent.map { settings.reductions[$0.kind] ?? 0 }.max() ?? 0
        return DoseWorking.Reduction(
            percent: percent, lookbackHours: settings.lookbackHours,
            activities: percent == 0 ? [] : recent.filter { settings.reductions[$0.kind] == percent },
            units: Tenths(raw: roundedQuotient(base.raw * percent, 100))
        )
    }

    /// Oldest first; events of one instant by identity.
    private static func ordered<Item>(_ items: [Item], by key: (Item) -> (time: LocalInstant, id: UUID)) -> [Item] {
        items.sorted { first, second in
            let (first, second) = (key(first), key(second))
            return (first.time.instant, first.id.uuidString) < (second.time.instant, second.id.uuidString)
        }
    }

    // MARK: Times

    // Times are compared in whole milliseconds, as records are stored, so each edge is exact.

    static func milliseconds(minutes: Int64) -> Int64 {
        minutes * 60_000
    }

    /// How long before the reference a time is; negative for one after it.
    private static func age(of time: Date, at reference: LocalInstant) -> Int64 {
        reference.instant.milliseconds - time.milliseconds
    }

    /// The fraction of the curve left for something at `time`; nil where it does not count, being
    /// after the reference or the whole duration before it (5.3, 5.4).
    private static func fraction(of time: LocalInstant, at reference: LocalInstant) -> Double? {
        let age = age(of: time.instant, at: reference)
        guard 0..<duration ~= age else { return nil }
        return InsulinCurve.fractionRemaining(minutes: Double(age) / Double(milliseconds(minutes: 1)))
    }

    static func isBeside(_ first: LocalInstant, _ second: LocalInstant) -> Bool {
        abs(age(of: first.instant, at: second)) <= beside
    }

    /// Whether a meal or intake is recent enough to be dosed for unasked: from 45 minutes before
    /// the present to the present (8.3, 8.6).
    static func isRecent(_ time: LocalInstant, at present: LocalInstant) -> Bool {
        0...beside ~= age(of: time.instant, at: present)
    }
}
