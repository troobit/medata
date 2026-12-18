import Foundation
import Synchronization

/// A quick-add preset: a name and the amounts of an intake (4.1). It holds no reference to the
/// events written from it or to a meal it was made from (4.5, 4.7).
public struct Preset: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var name: String
    /// Grams; from 0 where alcohol is held.
    public var carbs: Int
    public var protein: Int?
    public var fat: Int?
    /// Standard drinks, to one decimal place.
    public var alcohol: Double?

    public init(id: UUID = UUID(), name: String, carbs: Int, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil) {
        self.id = id
        self.name = name
        self.carbs = carbs
        self.protein = protein
        self.fat = fat
        self.alcohol = alcohol
    }

    /// The names of the intake's own `detail` keys, so the export reads the same in both places.
    private enum CodingKeys: String, CodingKey {
        case id, name
        case carbs = "carbs_g"
        case protein = "protein_g"
        case fat = "fat_g"
        case alcohol = "alcohol_std"
    }
}

/// The quick-add presets: one JSON array under the `UserDefaults` key `records.presets`, not a
/// database table, so deleting records never touches them (4.1, 10.10; records design, Presets).
public struct Presets: Sendable {
    public static let key = "records.presets"

    /// The presets of 4.6, written once, when the key is absent.
    public static let starting: [Preset] = [
        Preset(id: UUID(uuidString: "6A3C1D52-0E3B-4E0B-9C4B-1F2A7A0D0001")!, name: "A pint", carbs: 17, alcohol: 2.2),
        Preset(id: UUID(uuidString: "6A3C1D52-0E3B-4E0B-9C4B-1F2A7A0D0002")!, name: "🥣 Weetbix", carbs: 37),
        Preset(id: UUID(uuidString: "6A3C1D52-0E3B-4E0B-9C4B-1F2A7A0D0003")!, name: "Chips", carbs: 40),
    ]

    /// `UserDefaults` is documented as thread-safe but is not marked `Sendable`.
    nonisolated(unsafe) private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every preset in alphabetical order of name (4.2). Writes the starting presets when the key is
    /// absent and never otherwise, so a deleted one stays deleted (4.6).
    public func all() -> [Preset] {
        guard let data = defaults.data(forKey: Self.key) else {
            store(Self.starting)
            return Self.sorted(Self.starting)
        }
        return Self.sorted((try? JSONDecoder().decode([Preset].self, from: data)) ?? [])
    }

    /// Inserts the preset, or replaces the one with its id. Throws `EntryError.outOfRange` and
    /// stores nothing where `validated` does (4.1).
    public func save(_ preset: Preset) throws {
        let preset = try Self.validated(preset)
        var presets = all().filter { $0.id != preset.id }
        presets.append(preset)
        store(presets)
    }

    /// The preset as it is stored: its name trimmed of surrounding white space, which must leave 1
    /// to 40 characters (one emoji is one), and its amounts as the carbohydrate row of `HandEntry`
    /// accepts them. Throws `EntryError.outOfRange` otherwise (4.1).
    public static func validated(_ preset: Preset) throws -> Preset {
        var preset = preset
        preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1 ... 40).contains(preset.name.count) else { throw EntryError.outOfRange }
        preset.alcohol = try HandEntry.checkIntake(carbs: preset.carbs, protein: preset.protein, fat: preset.fat, alcohol: preset.alcohol)
        return preset
    }

    public func delete(_ id: UUID) {
        store(all().filter { $0.id != id })
    }

    /// Sends once for each change to the stored presets, by any `Presets` in this process.
    public func changes() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        nonisolated(unsafe) let defaults = defaults
        let last = Mutex(defaults.data(forKey: Self.key))
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
        ) { _ in
            let current = defaults.data(forKey: Self.key)
            let changed = last.withLock { last in
                defer { last = current }
                return last != current
            }
            if changed { continuation.yield() }
        }
        let registration = Registration(observer)
        continuation.onTermination = { _ in registration.remove() }
        return stream
    }

    private func store(_ presets: [Preset]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // An array of these values always encodes.
        defaults.set(try? encoder.encode(presets), forKey: Self.key)
    }

    /// By name, ignoring case and reading digits as numbers, in `en_IE`; equal names by id.
    private static func sorted(_ presets: [Preset]) -> [Preset] {
        let locale = Locale(identifier: "en_IE")
        return presets.sorted { a, b in
            switch a.name.compare(b.name, options: [.caseInsensitive, .numeric], locale: locale) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.id.uuidString < b.id.uuidString
            }
        }
    }
}

/// Removes a `NotificationCenter` observer when its stream ends. The token is only handed back to
/// `NotificationCenter`, which may be called from any thread, so sharing it is safe.
private final class Registration: @unchecked Sendable {
    private let observer: any NSObjectProtocol

    init(_ observer: any NSObjectProtocol) {
        self.observer = observer
    }

    func remove() {
        NotificationCenter.default.removeObserver(observer)
    }
}
