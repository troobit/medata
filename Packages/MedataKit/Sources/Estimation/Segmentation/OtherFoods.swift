import Foundation
import Platform

/// Another food of the same kind and how strongly the segmenter supported it over a detected food's
/// pixels, as its mean probability in thousandths.
public struct OtherFood: Sendable, Codable, Equatable {
    public var classIndex: Int
    public var thousandths: Int

    public init(classIndex: Int, thousandths: Int) {
        self.classIndex = classIndex
        self.thousandths = thousandths
    }
}

public enum OtherFoodsError: Error {
    case maskDoesNotMatchScores
}

/// Up to five other foods of the same kind for a detected food of the list (3.8; estimation design,
/// Other foods). Keeping them changes no figure, and failing to make them fails nothing.
public enum OtherFoods {
    static let kept = 5

    /// `rank`, with a failure logged as `others.failed` and given as no other foods.
    public static func ranked(food: Int, mask: FoodMask, scores: ClassScores, log: Log) -> [OtherFood] {
        do {
            return try rank(food: food, mask: mask, scores: scores)
        } catch {
            log.error("others.failed")
            return []
        }
    }

    /// The softmax of the scores at every fourth pixel of the food's area in both axes, averaged for
    /// each list food of the same kind other than the food itself, highest first, ties to the lower
    /// index. Classes of the other kind, background and the two special classes are left out before
    /// ranking. `Unknown food` has none.
    public static func rank(food: Int, mask: FoodMask, scores: ClassScores) throws -> [OtherFood] {
        guard mask.size == scores.size, scores.classCount == FoodList.classCount else {
            throw OtherFoodsError.maskDoesNotMatchScores
        }
        guard let kind = FoodList.kind(of: food) else { return [] }
        let candidates = FoodList.keys.indices.filter { $0 != food && FoodList.kind(of: $0) == kind }
        let (size, count) = (mask.size, mask.size.count)
        let (values, classes) = (scores.values, mask.classes)
        var sums = [Double](repeating: 0, count: scores.classCount)
        var exponentials = [Double](repeating: 0, count: scores.classCount)
        var samples = 0
        for y in stride(from: 0, to: size.height, by: 4) {
            for x in stride(from: 0, to: size.width, by: 4) where classes[y * size.width + x] == UInt8(food) {
                let pixel = y * size.width + x
                var top = -Double.infinity
                for index in 0..<scores.classCount {
                    top = max(top, Double(values[index * count + pixel]))
                }
                var total = 0.0
                for index in 0..<scores.classCount {
                    exponentials[index] = exp(Double(values[index * count + pixel]) - top)
                    total += exponentials[index]
                }
                for index in candidates {
                    sums[index] += exponentials[index] / total
                }
                samples += 1
            }
        }
        guard samples > 0 else { return [] }
        let means = candidates.map { (index: $0, mean: sums[$0] / Double(samples)) }
        return means.sorted { $0.mean > $1.mean || ($0.mean == $1.mean && $0.index < $1.index) }
            .prefix(kept)
            .map { OtherFood(classIndex: $0.index, thousandths: Int(($0.mean * 1000).rounded())) }
    }
}
