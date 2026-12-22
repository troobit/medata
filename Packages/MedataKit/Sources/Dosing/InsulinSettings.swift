import Foundation
import Platform
import Records
import Synchronization

// MARK: - Setting types

/// One insulin setting's value. The failable initialiser holds its range, so a value outside it
/// cannot exist and is never stored (10.4).
public protocol RangedSetting: Codable, Equatable, Sendable {
    associatedtype Raw: Codable & Equatable & Sendable
    var raw: Raw { get }
    init?(_ raw: Raw)
}

extension RangedSetting {
    // Stored as the bare value. A stored value outside the range does not decode.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let value = Self(try container.decode(Raw.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "outside the setting's range")
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }
}

// Each initialiser is in an extension so the type keeps its internal memberwise one, which the
// starting values below use.

/// 1 to 40 characters (10.2).
public struct ProductName: RangedSetting { public let raw: String }
extension ProductName {
    public init?(_ raw: String) {
        guard (1...40).contains(raw.count) else { return nil }
        self.raw = raw
    }
}

/// 1.0 to 60.0 g/U (2.4).
public struct Ratio: RangedSetting { public let raw: Tenths }
extension Ratio {
    public init?(_ raw: Tenths) {
        guard (10...600).contains(raw.raw) else { return nil }
        self.raw = raw
    }
}

/// 4.0 to 10.0 mmol/L (4.3).
public struct CorrectionTarget: RangedSetting { public let raw: Tenths }
extension CorrectionTarget {
    public init?(_ raw: Tenths) {
        guard (40...100).contains(raw.raw) else { return nil }
        self.raw = raw
    }
}

/// 0.1 to 20.0 mmol/L per U (4.3).
public struct Sensitivity: RangedSetting { public let raw: Tenths }
extension Sensitivity {
    public init?(_ raw: Tenths) {
        guard (1...200).contains(raw.raw) else { return nil }
        self.raw = raw
    }
}

/// 0 to 100 per cent (3.1).
public struct ReductionPercent: RangedSetting { public let raw: Int }
extension ReductionPercent {
    public init?(_ raw: Int) {
        guard (0...100).contains(raw) else { return nil }
        self.raw = raw
    }
}

/// 1 to 72 hours (3.3).
public struct Lookback: RangedSetting { public let raw: Int }
extension Lookback {
    public init?(_ raw: Int) {
        guard (1...72).contains(raw) else { return nil }
        self.raw = raw
    }
}

/// A local time of day in minutes from midnight, 0 to 1439 (14.1).
public struct MinuteOfDay: RangedSetting { public let raw: Int }
extension MinuteOfDay {
    public init?(_ raw: Int) {
        guard (0...1439).contains(raw) else { return nil }
        self.raw = raw
    }
}

/// 1 to 999 g (14.1).
public struct UsualMealGrams: RangedSetting { public let raw: Int }
extension UsualMealGrams {
    public init?(_ raw: Int) {
        guard (1...999).contains(raw) else { return nil }
        self.raw = raw
    }
}

/// 5 to 240 minutes in steps of 5 (12.2).
public struct ReminderInterval: RangedSetting { public let raw: Int }
extension ReminderInterval {
    public init?(_ raw: Int) {
        guard (5...240).contains(raw), raw.isMultiple(of: 5) else { return nil }
        self.raw = raw
    }
}

/// 0 to 12 (12.2).
public struct RepeatCount: RangedSetting { public let raw: Int }
extension RepeatCount {
    public init?(_ raw: Int) {
        guard (0...12).contains(raw) else { return nil }
        self.raw = raw
    }
}

// MARK: - Settings

/// Every insulin setting, as one value under the `UserDefaults` key `dosing.settings` (dosing
/// design, Insulin settings). A ratio, the target, a sensitivity and the usual meal's three
/// values are absent until the user sets them.
public struct InsulinSettings: Codable, Equatable, Sendable {
    public var bolusProduct = ProductName(raw: "Fiasp")
    public var basalProduct = ProductName(raw: "Lantus")
    /// The ratios the user has set. The calculation uses `Band.defaultRatio` for the others (2.4).
    public var ratios: [Band: Ratio] = [:]
    public var target: CorrectionTarget?
    public var sensitivities: [Band: Sensitivity] = [:]
    /// By the kind as it is stored on an activity (records 7.1). A kind with none has 0 (3.1).
    var reductions: [String: ReductionPercent] = [:]
    public var lookback = Lookback(raw: 36)
    public var usualMealStart: MinuteOfDay?
    public var usualMealEnd: MinuteOfDay?
    public var usualMealGrams: UsualMealGrams?
    public var reminderInterval = ReminderInterval(raw: 30)
    public var repeats = RepeatCount(raw: 4)

    public init() {}

    // A key that is not stored reads as the value the setting has until set.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        bolusProduct = try values.decodeIfPresent(ProductName.self, forKey: .bolusProduct) ?? bolusProduct
        basalProduct = try values.decodeIfPresent(ProductName.self, forKey: .basalProduct) ?? basalProduct
        ratios = try values.decodeIfPresent([Band: Ratio].self, forKey: .ratios) ?? [:]
        target = try values.decodeIfPresent(CorrectionTarget.self, forKey: .target)
        sensitivities = try values.decodeIfPresent([Band: Sensitivity].self, forKey: .sensitivities) ?? [:]
        reductions = try values.decodeIfPresent([String: ReductionPercent].self, forKey: .reductions) ?? [:]
        lookback = try values.decodeIfPresent(Lookback.self, forKey: .lookback) ?? lookback
        usualMealStart = try values.decodeIfPresent(MinuteOfDay.self, forKey: .usualMealStart)
        usualMealEnd = try values.decodeIfPresent(MinuteOfDay.self, forKey: .usualMealEnd)
        usualMealGrams = try values.decodeIfPresent(UsualMealGrams.self, forKey: .usualMealGrams)
        reminderInterval = try values.decodeIfPresent(ReminderInterval.self, forKey: .reminderInterval) ?? reminderInterval
        repeats = try values.decodeIfPresent(RepeatCount.self, forKey: .repeats) ?? repeats
    }

    /// The reduction of one activity kind.
    public subscript(reduction kind: ActivityKind) -> ReductionPercent {
        get { reductions[kind.rawValue] ?? ReductionPercent(raw: 0) }
        set { reductions[kind.rawValue] = newValue }
    }

    /// The product name set for a kind of insulin, which a new dose is stored with.
    public func product(for kind: InsulinKind) -> ProductName {
        kind == .bolus ? bolusProduct : basalProduct
    }

    /// The usual meal, which is on only with its start, end and grams all set (14.1).
    public var usualMeal: UsualMeal? {
        guard let usualMealStart, let usualMealEnd, let usualMealGrams else { return nil }
        return UsualMeal(startMinute: usualMealStart.raw, endMinute: usualMealEnd.raw, grams: usualMealGrams.raw)
    }

    /// The part the calculation reads.
    public var dose: DoseSettings {
        DoseSettings(
            ratios: ratios.mapValues(\.raw), sensitivities: sensitivities.mapValues(\.raw), target: target?.raw,
            reductions: reductions.mapValues(\.raw), lookbackHours: lookback.raw, usualMeal: usualMeal
        )
    }
}

/// The settings `DoseCalculator.calculate` reads, as plain values.
public struct DoseSettings: Equatable, Codable, Sendable {
    /// The ratios the user has set, in g/U.
    public var ratios: [Band: Tenths]
    /// In mmol/L per U; a band with none has no glucose correction (4.4).
    public var sensitivities: [Band: Tenths]
    /// The correction target in mmol/L.
    public var target: Tenths?
    /// Per cent, by the kind stored on an activity.
    public var reductions: [String: Int]
    public var lookbackHours: Int
    public var usualMeal: UsualMeal?

    public init(
        ratios: [Band: Tenths] = [:], sensitivities: [Band: Tenths] = [:], target: Tenths? = nil,
        reductions: [String: Int] = [:], lookbackHours: Int = 36, usualMeal: UsualMeal? = nil
    ) {
        self.ratios = ratios
        self.sensitivities = sensitivities
        self.target = target
        self.reductions = reductions
        self.lookbackHours = lookbackHours
        self.usualMeal = usualMeal
    }
}

/// A meal the user regularly eats and sometimes does not record (14.1). The window is in local
/// minutes of the day, both ends included; one whose end is earlier than its start runs through
/// midnight.
public struct UsualMeal: Equatable, Codable, Sendable {
    public var startMinute: Int
    public var endMinute: Int
    public var grams: Int

    public init(startMinute: Int, endMinute: Int, grams: Int) {
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.grams = grams
    }

    func holds(minuteOfDay minute: Int) -> Bool {
        startMinute <= endMinute
            ? (startMinute...endMinute).contains(minute)
            : minute >= startMinute || minute <= endMinute
    }
}

// MARK: - Store

public enum InsulinSettingsError: Error, Equatable {
    /// The value is outside its setting's range; nothing was written.
    case outOfRange
}

/// Reads and writes the insulin settings (section 10). They are in `UserDefaults`, not the
/// database, so a write changes no record or snapshot (10.5) and a build that recreates the
/// database keeps them. The app creates one store; copies share their subscribers.
public struct InsulinSettingsStore: Sendable {
    public static let key = "dosing.settings"

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let subscribers = Subscribers()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The stored settings; the starting ones where none are stored or they cannot be read.
    public func read() -> InsulinSettings {
        guard let text = defaults.string(forKey: Self.key),
              let settings = try? JSONDecoder().decode(InsulinSettings.self, from: Data(text.utf8))
        else { return InsulinSettings() }
        return settings
    }

    /// One element after each successful `set`.
    public func changes() -> AsyncStream<Void> {
        subscribers.subscribe()
    }

    /// Sets one setting. Throws `InsulinSettingsError.outOfRange` before any write for a value
    /// outside its range, and the setting keeps the value it had (10.4).
    public func set<V: RangedSetting>(_ keyPath: WritableKeyPath<InsulinSettings, V>, to value: V.Raw) throws {
        guard let value = V(value) else { throw InsulinSettingsError.outOfRange }
        try write { $0[keyPath: keyPath] = value }
    }

    /// Sets a setting that can be absent; nil clears it (4.3, 14.1).
    public func set<V: RangedSetting>(_ keyPath: WritableKeyPath<InsulinSettings, V?>, to value: V.Raw?) throws {
        var setting: V?
        if let value {
            guard let held = V(value) else { throw InsulinSettingsError.outOfRange }
            setting = held
        }
        try write { $0[keyPath: keyPath] = setting }
    }

    /// The settings as the export archive takes them (records 12.1): the JSON value in one row.
    public func exportSettings() -> [ExportSetting] {
        [ExportSetting(owner: "dosing", key: Self.key, value: (try? Self.json(read())) ?? "{}")]
    }

    private func write(_ change: (inout InsulinSettings) -> Void) throws {
        // One change at a time, so two writers cannot each store over the other's.
        try subscribers.announcing {
            var settings = read()
            change(&settings)
            defaults.set(try Self.json(settings), forKey: Self.key)
        }
    }

    private static func json(_ settings: InsulinSettings) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(settings), as: UTF8.self)
    }
}

/// Who listens for a change of the settings, or of the scheduled doses.
final class Subscribers: Sendable {
    private let continuations = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    /// With no store left nothing more can be sent, so each stream ends.
    deinit {
        for continuation in continuations.withLock({ Array($0.values) }) {
            continuation.finish()
        }
    }

    func subscribe() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let id = UUID()
            continuations.withLock { $0[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                self?.continuations.withLock { $0[id] = nil }
            }
        }
    }

    /// Runs `write` alone and, where it does not throw, tells every subscriber.
    func announcing(_ write: () throws -> Void) throws {
        let listening = try continuations.withLock { continuations in
            try write()
            return Array(continuations.values)
        }
        for continuation in listening {
            continuation.yield()
        }
    }
}
