import Foundation
import Platform
import Records

/// The choices of the Voice page, kept in `UserDefaults` as one value under one key.
public struct VoiceSettings: Codable, Sendable, Equatable {
    static let key = "voice.settings"

    /// Whether a spoken dose with no kind is a bolus; off until the user turns it on (1.5).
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
            defaults.data(forKey: VoiceSettings.key).flatMap { try? JSONDecoder().decode(VoiceSettings.self, from: $0) }
                ?? VoiceSettings()
        }

        public func write(_ settings: VoiceSettings) {
            defaults.set(try? JSONEncoder().encode(settings), forKey: VoiceSettings.key)
        }

        /// The settings as the export archive takes them (records 12.1): the JSON value in one row.
        public func exportSettings() -> [ExportSetting] {
            let value = (try? JSONEncoder().encode(read())).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return [ExportSetting(owner: "voice", key: VoiceSettings.key, value: value)]
        }
    }
}

/// The records voice wrote last, by any route, for `undo the last record` (5.2): one JSON array in
/// `UserDefaults`. A reading has no `detail` in which to say that voice wrote it (Q17).
public struct VoiceJournal: Sendable {
    static let key = "voice.recorded"
    /// How far back undoing by voice reaches; an older record is deleted in Records.
    static let limit = 20

    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    private nonisolated(unsafe) let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func add(_ ref: RecordRef) {
        store(Array(([ref] + newestFirst()).prefix(Self.limit)))
    }

    public func remove(_ ref: RecordRef) {
        store(newestFirst().filter { $0 != ref })
    }

    public func newestFirst() -> [RecordRef] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([RecordRef].self, from: $0) } ?? []
    }

    private func store(_ refs: [RecordRef]) {
        defaults.set(try? JSONEncoder().encode(refs), forKey: Self.key)
    }
}
