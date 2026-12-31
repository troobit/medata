import Foundation
import Platform
import Records

/// What the user has set for voice. Kept in `UserDefaults` as one JSON value, so a change touches no record.
public struct VoiceSettings: Codable, Sendable, Equatable {
    static let key = "voice.settings"

    /// `Bolus when no kind is said` (voice 1.5): off until the user turns it on.
    public var bolusWhenNoKind = false

    public init(bolusWhenNoKind: Bool = false) {
        self.bolusWhenNoKind = bolusWhenNoKind
    }

    public struct Store: Sendable {
        /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
        private nonisolated(unsafe) let defaults: UserDefaults

        public init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
        }

        /// The stored settings, or the starting ones when none are stored or they cannot be read.
        public func read() -> VoiceSettings {
            guard let text = defaults.string(forKey: VoiceSettings.key),
                let stored = try? JSONDecoder().decode(VoiceSettings.self, from: Data(text.utf8))
            else { return VoiceSettings() }
            return stored
        }

        public func write(_ settings: VoiceSettings) {
            defaults.set(Self.text(settings), forKey: VoiceSettings.key)
        }

        /// The settings as the export archive takes them (records 12.1): the JSON value in one row.
        public func exportSettings() -> [ExportSetting] {
            [ExportSetting(owner: "voice", key: VoiceSettings.key, value: Self.text(read()))]
        }

        private static func text(_ settings: VoiceSettings) -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            // A value of booleans always encodes.
            return (try? encoder.encode(settings)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }
}

/// The records voice wrote last, by any route, newest first (voice 5.2): what `undo` works back through. One JSON
/// array of record references in `UserDefaults`, since a reading has no field in which to say that voice wrote it.
public struct VoiceJournal: Sendable {
    static let key = "voice.recorded"

    /// How far back undoing by voice reaches; an older record is deleted in Records.
    public static let limit = 20

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Puts the record first. The oldest goes where there are then more than `limit`.
    public func add(_ ref: RecordRef) {
        write([ref] + newestFirst().filter { $0 != ref })
    }

    public func remove(_ ref: RecordRef) {
        write(newestFirst().filter { $0 != ref })
    }

    /// Empty where nothing is stored or it cannot be read.
    public func newestFirst() -> [RecordRef] {
        guard let text = defaults.string(forKey: Self.key),
            let stored = try? JSONDecoder().decode([RecordRef].self, from: Data(text.utf8))
        else { return [] }
        return stored
    }

    private func write(_ refs: [RecordRef]) {
        // An array of identities always encodes.
        guard let data = try? JSONEncoder().encode(Array(refs.prefix(Self.limit))) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Self.key)
    }
}
