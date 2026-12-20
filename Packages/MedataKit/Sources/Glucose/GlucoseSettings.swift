import Foundation
import Platform
import WidgetShared

/// The hold window, the target range and the `cgm` connection (glucose 5.8, 8.2, 9.1, 9.2). Every
/// setter keeps its value to the allowed range and step; a change touches no record.
public struct GlucoseSettings: Codable, Sendable, Equatable {
    /// The key in `UserDefaults.standard`.
    public static let key = "glucose.settings"

    /// 5 to 30 minutes in steps of 5 (8.2).
    public var holdWindowMinutes: Int {
        didSet { holdWindowMinutes = Self.clamped(holdWindowMinutes) }
    }

    /// Lower bound 3.0 to 6.0, upper 6.1 to 15.0, each to one decimal place (9.2).
    public var target: TargetRange {
        didSet { target = Self.clamped(target) }
    }

    /// LibreLinkUp until the user chooses: it is the working connection until the sensor's
    /// decoder exists (glucose design, Sensor; decision Q22).
    public var cgmConnection: CgmConnection

    public init(
        holdWindowMinutes: Int = 15, target: TargetRange = TargetRange(lower: 3.9, upper: 10.0),
        cgmConnection: CgmConnection = .libreLinkUp
    ) {
        self.holdWindowMinutes = Self.clamped(holdWindowMinutes)
        self.target = Self.clamped(target)
        self.cgmConnection = cgmConnection
    }

    public var holdWindow: TimeInterval {
        TimeInterval(holdWindowMinutes * 60)
    }

    // MARK: Stored

    /// The stored settings, or the defaults when none are stored or they cannot be read.
    public static func load(from defaults: UserDefaults) -> GlucoseSettings {
        guard let data = defaults.data(forKey: key), let stored = try? JSONDecoder().decode(GlucoseSettings.self, from: data) else {
            return GlucoseSettings()
        }
        return GlucoseSettings(holdWindowMinutes: stored.holdWindowMinutes, target: stored.target, cgmConnection: stored.cgmConnection)
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// The hold window and the target range as the export archive holds them (records 12.1).
    public func exportSettings() -> [ExportSetting] {
        [
            ExportSetting(owner: "glucose", key: "glucose.holdWindowMinutes", value: "\(holdWindowMinutes)"),
            ExportSetting(owner: "glucose", key: "glucose.targetLower", value: "\(target.lower)"),
            ExportSetting(owner: "glucose", key: "glucose.targetUpper", value: "\(target.upper)"),
        ]
    }

    // MARK: Ranges

    private static func clamped(_ minutes: Int) -> Int {
        min(30, max(5, Int((Double(minutes) / 5).rounded()) * 5))
    }

    private static func clamped(_ range: TargetRange) -> TargetRange {
        TargetRange(lower: min(6.0, max(3.0, oneDecimal(range.lower))), upper: min(15.0, max(6.1, oneDecimal(range.upper))))
    }

    private static func oneDecimal(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
