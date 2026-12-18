import Foundation
import Records

/// What the Graph draws and how its glucose axis ends (records 11.8). The three series buttons and
/// the options sheet change the same value, which `GraphModel` keeps in `UserDefaults`.
struct GraphOptions: Equatable, Sendable {
    /// The fixed maximums the glucose axis can have, in mmol/L.
    static let maximums = 8...25

    var carbs = true
    var glucose = true
    var insulin = true
    var targetBand = true
    /// The fixed maximum of the glucose axis in mmol/L; nil for automatic.
    var glucoseAxisMax: Int?

    var axis: GlucoseAxis {
        glucoseAxisMax.map { .fixed(Double($0)) } ?? .automatic
    }

    init() {}

    /// The stored options; a key that is absent is the first-use value.
    init(defaults: UserDefaults) {
        carbs = defaults.object(forKey: Key.carbs) as? Bool ?? true
        glucose = defaults.object(forKey: Key.glucose) as? Bool ?? true
        insulin = defaults.object(forKey: Key.insulin) as? Bool ?? true
        targetBand = defaults.object(forKey: Key.targetBand) as? Bool ?? true
        glucoseAxisMax = (defaults.object(forKey: Key.glucoseAxisMax) as? Int).map(Self.inRange)
    }

    func save(to defaults: UserDefaults) {
        defaults.set(carbs, forKey: Key.carbs)
        defaults.set(glucose, forKey: Key.glucose)
        defaults.set(insulin, forKey: Key.insulin)
        defaults.set(targetBand, forKey: Key.targetBand)
        // Absent for automatic.
        defaults.set(glucoseAxisMax, forKey: Key.glucoseAxisMax)
    }

    static func inRange(_ maximum: Int) -> Int {
        min(max(maximum, maximums.lowerBound), maximums.upperBound)
    }

    private enum Key {
        static let carbs = "graph.carbs"
        static let glucose = "graph.glucose"
        static let insulin = "graph.insulin"
        static let targetBand = "graph.targetBand"
        static let glucoseAxisMax = "graph.glucoseAxisMax"
    }
}
