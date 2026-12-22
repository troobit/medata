import Foundation
import Platform
import Records
import Synchronization

/// One value of the insulin settings. Its failable initialiser holds its range, so a value
/// outside it cannot be made, set or read back (dosing 10.4).
public protocol RangedSetting: RawRepresentable, Codable, Equatable, Sendable {}

/// 1 to 40 characters (10.2).
public struct ProductName: RangedSetting {
    public let rawValue: String

    public init?(rawValue: String) {
        guard 1...40 ~= rawValue.count else { return nil }
        self.rawValue = rawValue
    }
}

/// Grams of carbohydrate one unit covers, 1.0 to 60.0 (2.4).
public struct Ratio: RangedSetting {
    public static let range = Tenths(raw: 10)...Tenths(raw: 600)
    public let rawValue: Tenths

    /// The same ratio as units for 10 g: 2.0 for 5.0 g/U (10.3).
    public var unitsPer10Grams: Tenths {
        Tenths(raw: roundedQuotient(1000, rawValue.raw))
    }

    public init?(rawValue: Tenths) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// mmol/L, 4.0 to 10.0 (4.3).
public struct CorrectionTarget: RangedSetting {
    public static let range = Tenths(raw: 40)...Tenths(raw: 100)
    public let rawValue: Tenths

    public init?(rawValue: Tenths) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// mmol/L one unit lowers glucose by, 0.1 to 20.0 (4.3).
public struct Sensitivity: RangedSetting {
    public static let range = Tenths(raw: 1)...Tenths(raw: 200)
    public let rawValue: Tenths

    public init?(rawValue: Tenths) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// Whole per cent, 0 to 100 (3.1).
public struct ActivityReduction: RangedSetting {
    public static let range = 0...100
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// Whole hours, 1 to 72 (3.3).
public struct Lookback: RangedSetting {
    public static let range = 1...72
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// A local time of day in minutes since midnight (14.1).
public struct MinuteOfDay: RangedSetting {
    public static let range = 0...1439
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// Whole grams, 1 to 999, as hand entry has carbohydrate (14.1).
public struct UsualMealGrams: RangedSetting {
    public static let range = HandEntry.carbs
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// Minutes between reminders, 5 to 240 in steps of 5 (12.2).
public struct ReminderInterval: RangedSetting {
    public static let step = 5
    public static let range = 5...240
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue, rawValue.isMultiple(of: Self.step) else { return nil }
        self.rawValue = rawValue
    }
}

/// How many times a reminder repeats, 0 to 12 (12.2).
public struct RepeatCount: RangedSetting {
    public static let range = 0...12
    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.range ~= rawValue else { return nil }
        self.rawValue = rawValue
    }
}

/// A setting in tenths is written as its count, as one in whole numbers is.
extension RangedSetting where RawValue == Tenths {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let setting = Self(rawValue: try container.decode(Tenths.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "outside its range")
        }
        self = setting
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Every insulin setting but the scheduled doses (dosing section 10). A ratio, the target, a
/// sensitivity and the parts of the usual meal are absent until set; the rest start as written here.
public struct InsulinSettings: Codable, Equatable, Sendable {
    /// The usual meal as it is typed, which is on once all three are set (14.1).
    public struct UsualMealFields: Codable, Equatable, Sendable {
        public var start: MinuteOfDay?
        public var end: MinuteOfDay?
        public var grams: UsualMealGrams?
    }

    // Each literal is in its range; the tests read every one.
    public var bolusProduct = ProductName(rawValue: "Fiasp")!
    public var basalProduct = ProductName(rawValue: "Lantus")!
    public var ratios: [Band: Ratio] = [:]
    public var target: CorrectionTarget?
    public var sensitivities: [Band: Sensitivity] = [:]
    var reductions: [ActivityKind: ActivityReduction] = [:]
    public var lookback = Lookback(rawValue: 36)!
    public var usualMeal = UsualMealFields()
    public var reminderInterval = ReminderInterval(rawValue: 30)!
    public var reminderRepeats = RepeatCount(rawValue: 4)!

    public init() {}

    /// A kind's reduction, 0 per cent until set (3.1).
    public subscript(reduction kind: ActivityKind) -> ActivityReduction {
        get { reductions[kind] ?? ActivityReduction(rawValue: 0)! }
        set { reductions[kind] = newValue }
    }

    /// The product name set for a kind (10.2).
    public func product(for kind: InsulinKind) -> String {
        switch kind {
        case .bolus: bolusProduct.rawValue
        case .basal: basalProduct.rawValue
        }
    }

    /// The part the calculation reads.
    public var dose: DoseSettings {
        var meal: UsualMeal?
        if let start = usualMeal.start, let end = usualMeal.end, let grams = usualMeal.grams {
            meal = UsualMeal(startMinute: start.rawValue, endMinute: end.rawValue, grams: grams.rawValue)
        }
        return DoseSettings(
            ratios: ratios.mapValues(\.rawValue), sensitivities: sensitivities.mapValues(\.rawValue), target: target?.rawValue,
            reductions: reductions.mapValues(\.rawValue), lookbackHours: lookback.rawValue, usualMeal: meal
        )
    }

    /// Reads each setting on its own. One that is missing or cannot be read is as it starts, so a
    /// build that adds a setting or narrows a range keeps the others.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<V: Decodable>(_ key: CodingKeys, or start: V) -> V {
            (try? container.decode(V.self, forKey: key)) ?? start
        }
        self.init()
        bolusProduct = read(.bolusProduct, or: bolusProduct)
        basalProduct = read(.basalProduct, or: basalProduct)
        ratios = read(.ratios, or: ratios)
        target = read(.target, or: target)
        sensitivities = read(.sensitivities, or: sensitivities)
        reductions = read(.reductions, or: reductions)
        lookback = read(.lookback, or: lookback)
        usualMeal = read(.usualMeal, or: usualMeal)
        reminderInterval = read(.reminderInterval, or: reminderInterval)
        reminderRepeats = read(.reminderRepeats, or: reminderRepeats)
    }
}

/// What the calculation reads of the insulin settings, as plain values.
public struct DoseSettings: Codable, Equatable, Sendable {
    /// g/U; a band with none takes its default (2.4).
    public var ratios: [Band: Tenths]
    /// mmol/L per U; a band with none gives no correction (4.4).
    public var sensitivities: [Band: Tenths]
    /// mmol/L.
    public var target: Tenths?
    /// Per cent; a kind with none is 0 (3.1).
    public var reductions: [ActivityKind: Int]
    public var lookbackHours: Int
    public var usualMeal: UsualMeal?

    public init(
        ratios: [Band: Tenths] = [:], sensitivities: [Band: Tenths] = [:], target: Tenths? = nil,
        reductions: [ActivityKind: Int] = [:], lookbackHours: Int = 36, usualMeal: UsualMeal? = nil
    ) {
        self.ratios = ratios
        self.sensitivities = sensitivities
        self.target = target
        self.reductions = reductions
        self.lookbackHours = lookbackHours
        self.usualMeal = usualMeal
    }
}

/// The meal assumed for a bolus in its window with no food recorded (14.1, 14.2).
public struct UsualMeal: Codable, Equatable, Sendable {
    /// Local minutes since midnight. An end before the start runs through midnight.
    public var startMinute: Int
    public var endMinute: Int
    public var grams: Int

    public init(startMinute: Int, endMinute: Int, grams: Int) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.grams = grams
    }

    /// Whether a local minute of the day is in the window, both its ends included.
    func contains(minuteOfDay minute: Int) -> Bool {
        startMinute <= endMinute ? startMinute...endMinute ~= minute : minute >= startMinute || minute <= endMinute
    }
}

/// The insulin settings, kept as one JSON value in `UserDefaults`, so a change to one touches no
/// record and no snapshot (10.5).
public struct InsulinSettingsStore: Sendable {
    static let key = "dosing.settings"

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    /// Held for each read-and-store of the settings, by every store, so two writers cannot each
    /// store over the other's change.
    private static let writing = Mutex(())

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func read() -> InsulinSettings {
        guard let text = defaults.string(forKey: Self.key),
              let settings = try? JSONDecoder().decode(InsulinSettings.self, from: Data(text.utf8))
        else { return InsulinSettings() }
        return settings
    }

    /// One element after each change, made through any store over the same `UserDefaults`.
    public func changes() -> AsyncStream<Void> {
        defaults.changes(of: Self.key)
    }

    /// Stores one setting. A value outside its range throws `EntryError.outOfRange` before
    /// anything is written (10.4).
    public func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V>, to value: V.RawValue) throws {
        guard let value = V(rawValue: value) else { throw EntryError.outOfRange }
        store { $0[keyPath: setting] = value }
    }

    /// Stores one setting that can be absent; nil clears it (4.3).
    public func set<V: RangedSetting>(_ setting: WritableKeyPath<InsulinSettings, V?>, to value: V.RawValue?) throws {
        let new = value.flatMap(V.init(rawValue:))
        guard (new == nil) == (value == nil) else { throw EntryError.outOfRange }
        store { $0[keyPath: setting] = new }
    }

    /// Switches the usual meal off (14.1).
    public func clearUsualMeal() {
        store { $0.usualMeal = InsulinSettings.UsualMealFields() }
    }

    /// The settings in force as the export archive takes them (records 12.1).
    public func exportSettings() -> [ExportSetting] {
        [ExportSetting(owner: "dosing", key: Self.key, value: Self.json(read()))]
    }

    // MARK: Private

    private func store(_ change: (inout InsulinSettings) -> Void) {
        Self.writing.withLock { _ in
            var settings = read()
            change(&settings)
            defaults.set(Self.json(settings), forKey: Self.key)
        }
    }

    private static func json(_ settings: InsulinSettings) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // Strings and whole numbers always encode.
        return (try? encoder.encode(settings)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
