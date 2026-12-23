import Estimation
import Foundation
import Training

/// One line of `calibration-samples.jsonl`: what a food weighed, and the volume in cm³ that each
/// method measured for it, before any factor (7.2). `calibration/fit.py` reads it.
struct CalibrationSample {
    static let file = "calibration-samples.jsonl"

    /// The attempt, or the name of a dataset's dish or object.
    var capture: String
    var use: CaptureUse?
    var split: CalibrationSplit
    /// `weighed`, or the dataset's identifier.
    var source: String
    var path: CapturePath
    var food: String
    var grams: Double
    /// Empty where the estimator found no region of the food.
    var volumes: [String: Double]

    func line() throws -> String {
        try json([
            "capture": .text(capture), "use": .optional(use?.rawValue), "split": .text(split.rawValue), "source": .text(source),
            "path": .text(path.rawValue), "food": .text(food), "grams": .number(grams), "volumes": Cell.json(volumes),
        ])
    }

    static func write(_ samples: [CalibrationSample], in folder: URL) throws {
        let lines = try samples.map { try $0.line() + "\n" }.joined()
        try Data(lines.utf8).write(to: folder.appending(path: file), options: .atomic)
    }
}

extension EstimationLogEntry {
    /// The measured volume of the foods numbered, taken together, by each method that gave all of them one.
    func volumes(of numbers: Set<Int>) -> [String: Double] {
        let foods = foods.filter { numbers.contains($0.number) }
        return Dictionary(uniqueKeysWithValues: Set(foods.flatMap(\.methods.keys)).compactMap { method in
            let volumes = foods.compactMap { $0.methods[method]?.measured }
            return volumes.count == foods.count ? (method, volumes.reduce(0, +)) : nil
        })
    }
}
