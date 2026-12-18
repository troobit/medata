import Foundation
import Platform
import Synchronization

/// A quick-add preset (records 4.1). It names no event and no meal (4.5, 4.7).
public struct Preset: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var name: String
    public var carbs: Int
    public var protein: Int?
    public var fat: Int?
    /// Standard drinks.
    public var alcohol: Double?

    public init(
        id: UUID = UUID(), name: String, carbs: Int, protein: Int? = nil, fat: Int? = nil, alcohol: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.carbs = carbs
        self.protein = protein
        self.fat = fat
        self.alcohol = alcohol
    }
}

/// The quick-add presets: one JSON array under the `UserDefaults` key `records.presets`, not a
/// database table, so no deletion of records touches them (records design, Presets; 10.10).
public struct Presets: Sendable {
    static let key = "records.presets"

    /// The three presets storage starts with (4.6).
    public static let starting = [
        Preset(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)), name: "A pint", carbs: 17, alcohol: 2.2),
        Preset(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2)), name: "🥣 Weetbix", carbs: 37),
        Preset(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3)), name: "Chips", carbs: 40),
    ]

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every preset in alphabetical order of name (4.2); presets of one name by identity, so the
    /// order is always the same.
    public func all() -> [Preset] {
        let locale = Locale(identifier: "en_IE")
        return stored().sorted { first, second in
            let order = first.name.compare(second.name, options: [.caseInsensitive, .numeric], range: nil, locale: locale)
            return order == .orderedSame ? first.id.uuidString < second.id.uuidString : order == .orderedAscending
        }
    }

    /// The preset as it would be stored, its name trimmed of surrounding white space. Throws
    /// `EntryError.outOfRange` unless the name has 1 to 40 characters, one emoji counting as one,
    /// and the amounts pass the carbohydrate row of hand entry (4.1).
    public static func validated(_ preset: Preset) throws -> Preset {
        var preset = preset
        preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard 1...40 ~= preset.name.count else { throw EntryError.outOfRange }
        _ = try HandEntry.intake(
            carbs: preset.carbs, protein: preset.protein, fat: preset.fat, alcohol: preset.alcohol, time: .distantPast
        )
        return preset
    }

    /// Stores the preset, in place of the stored one with its identity where there is one. An
    /// invalid preset throws and nothing is stored.
    public func save(_ preset: Preset) throws {
        let preset = try Self.validated(preset)
        var presets = stored()
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.append(preset)
        }
        store(presets)
    }

    public func delete(_ id: UUID) {
        store(stored().filter { $0.id != id })
    }

    /// One element after each change to the stored presets, made through any `Presets` over the
    /// same `UserDefaults`.
    public func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            nonisolated(unsafe) let defaults = defaults
            let last = Mutex(defaults.string(forKey: Self.key))
            // The notification is for any key, so only a change of this one is passed on.
            let observer = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification, object: defaults, queue: nil
            ) { _ in
                let text = defaults.string(forKey: Self.key)
                let changed = last.withLock { last in
                    defer { last = text }
                    return last != text
                }
                if changed { continuation.yield() }
            }
            // The token is only handed back to the notification centre, which is thread-safe.
            nonisolated(unsafe) let token = observer
            continuation.onTermination = { _ in NotificationCenter.default.removeObserver(token) }
        }
    }

    /// The presets as the export archive takes them (12.1): the stored JSON array in one row.
    public func exportSettings() -> [ExportSetting] {
        _ = stored()
        return [ExportSetting(owner: "records", key: Self.key, value: defaults.string(forKey: Self.key) ?? "[]")]
    }

    // MARK: Private

    /// The stored array. The starting presets are written when the key is absent and never
    /// otherwise, so a deleted one stays deleted and deleting all three leaves an empty array (4.6).
    private func stored() -> [Preset] {
        guard let text = defaults.string(forKey: Self.key) else {
            store(Self.starting)
            return Self.starting
        }
        return (try? JSONDecoder().decode([Preset].self, from: Data(text.utf8))) ?? []
    }

    private func store(_ presets: [Preset]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        // An array of strings and numbers always encodes.
        guard let data = try? encoder.encode(presets) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}
