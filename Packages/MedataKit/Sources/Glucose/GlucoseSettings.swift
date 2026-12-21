import Foundation
import Platform
import WidgetShared

/// The hold window, the target range and the `cgm` connection (glucose 8.2, 9.1, 9.2, 5.8). Kept
/// in `UserDefaults`, so a change touches no record. Every value set is brought into its range.
public struct GlucoseSettings: Codable, Sendable, Equatable {
    static let key = "glucose.settings"

    /// 5 to 30 minutes in steps of 5; 15 until set (8.2).
    public var holdWindowMinutes: Int {
        didSet { holdWindowMinutes = Self.holdWindow(holdWindowMinutes) }
    }

    /// Lower bound 3.0 to 6.0, upper 6.1 to 15.0, each to one decimal place; 3.9 to 10.0 until set (9.1, 9.2).
    public var target: TargetRange {
        didSet { target = Self.target(target) }
    }

    /// LibreLinkUp until set: it is the connection that reads while the sensor cannot be decoded.
    public var cgmConnection: CgmConnection

    public init(holdWindowMinutes: Int = 15, target: TargetRange = TargetRange(lower: 3.9, upper: 10.0), cgmConnection: CgmConnection = .libreLinkUp) {
        self.holdWindowMinutes = Self.holdWindow(holdWindowMinutes)
        self.target = Self.target(target)
        self.cgmConnection = cgmConnection
    }

    /// The stored settings, or the starting ones when none are stored or they cannot be read.
    public init(defaults: UserDefaults) {
        guard let data = defaults.data(forKey: Self.key), let stored = try? JSONDecoder().decode(GlucoseSettings.self, from: data) else {
            self.init()
            return
        }
        self.init(holdWindowMinutes: stored.holdWindowMinutes, target: stored.target, cgmConnection: stored.cgmConnection)
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// The hold window and the target range as the export archive takes them (records 12.1).
    public func exportSettings() -> [ExportSetting] {
        [
            ExportSetting(owner: "glucose", key: "glucose.hold", value: String(holdWindowMinutes)),
            ExportSetting(owner: "glucose", key: "glucose.target", value: String(format: "%.1f-%.1f", target.lower, target.upper)),
        ]
    }

    private static func holdWindow(_ minutes: Int) -> Int {
        min(max(Int((Double(minutes) / 5).rounded()) * 5, 5), 30)
    }

    private static func target(_ range: TargetRange) -> TargetRange {
        func bound(_ value: Double, _ limits: ClosedRange<Double>) -> Double {
            guard value.isFinite else { return limits.lowerBound }
            return min(max((value * 10).rounded() / 10, limits.lowerBound), limits.upperBound)
        }
        return TargetRange(lower: bound(range.lower, 3.0...6.0), upper: bound(range.upper, 6.1...15.0))
    }
}
