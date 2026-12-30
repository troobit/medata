import Foundation
import Platform

/// The two switches of the food lookup, both off until set.
public struct LookupSettings: Codable, Sendable, Equatable {
    /// Whether online sources are asked (4.1).
    public var online = false
    /// Whether the phone's position is used to find the place (4.2). It has no effect while `online` is off.
    public var useLocation = false

    public init(online: Bool = false, useLocation: Bool = false) {
        self.online = online
        self.useLocation = useLocation
    }

    /// The settings as one JSON value in `UserDefaults`, so a change touches no record.
    public struct Store: Sendable {
        static let key = "lookup.settings"

        /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
        private nonisolated(unsafe) let defaults: UserDefaults

        public init(defaults: UserDefaults = .standard) {
            self.defaults = defaults
        }

        /// The stored settings, or both off where none are stored or they cannot be read.
        public func read() -> LookupSettings {
            guard let text = defaults.string(forKey: Self.key) else { return LookupSettings() }
            return (try? JSONDecoder().decode(LookupSettings.self, from: Data(text.utf8))) ?? LookupSettings()
        }

        public func write(_ settings: LookupSettings) {
            defaults.set(Self.json(settings), forKey: Self.key)
        }

        /// The switches as the export archive takes them (records 12.1).
        public func exportSettings() -> [ExportSetting] {
            [ExportSetting(owner: "lookup", key: Self.key, value: Self.json(read()))]
        }

        private static func json(_ settings: LookupSettings) -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            // Two booleans always encode.
            return (try? encoder.encode(settings)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
    }
}
