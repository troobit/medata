import Foundation
import Platform

/// The lookup's two switches, both off until set (lookup 4.1, 4.2). Kept in `UserDefaults`, so a
/// change touches no record.
public struct LookupSettings: Codable, Sendable, Equatable {
    /// The food and any place may be sent to the online sources.
    public var online = false
    /// The phone's position may be read to find the place.
    public var useLocation = false

    public init(online: Bool = false, useLocation: Bool = false) {
        self.online = online
        self.useLocation = useLocation
    }

    public struct Store: Sendable {
        static let key = "lookup.settings"

        /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
        private nonisolated(unsafe) let defaults: UserDefaults

        public init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
        }

        /// The stored settings, or both off when none are stored or they cannot be read.
        public func read() -> LookupSettings {
            defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(LookupSettings.self, from: $0) } ?? LookupSettings()
        }

        public func write(_ settings: LookupSettings) {
            defaults.set(Self.json(settings), forKey: Self.key)
        }

        /// The switches as the export archive takes them (records 12.1). The FoodData Central key is
        /// a credential and is not among them.
        public func exportSettings() -> [ExportSetting] {
            [ExportSetting(owner: "lookup", key: Self.key, value: String(decoding: Self.json(read()), as: UTF8.self))]
        }

        private static func json(_ settings: LookupSettings) -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            // Two Booleans always encode.
            return (try? encoder.encode(settings)) ?? Data()
        }
    }
}
