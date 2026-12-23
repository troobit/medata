import Foundation
import Platform

/// A food the segmenter also supported over a detected food's pixels (3.8).
public struct OtherFood: Sendable, Codable, Equatable {
    /// A food-list index.
    public var index: Int
    /// The mean probability the segmenter gave it over the food's pixels, in thousandths.
    public var thousandths: Int

    public init(index: Int, thousandths: Int) {
        self.index = index
        self.thousandths = thousandths
    }

    public var key: String { FoodList.foods[index].key }
}

/// Up to five other foods of the same kind for a detected food, ranked by how strongly the
/// segmenter supported each over that food's pixels. Keeping them changes no figure.
public enum OtherFoods {
    public struct Failure: Error, Equatable {}

    /// The softmax of the scores at every fourth pixel of the food's top-down area in both axes,
    /// averaged for each class of the same kind other than the food itself; the five highest,
    /// ties to the lower index. Classes of the other kind, background and the two special classes
    /// are left out before ranking.
    public static func rank(for food: DetectedFood, in mask: FoodMask, scores: ClassScores) throws -> [OtherFood] {
        guard mask.size == scores.size, scores.classes == FoodList.classCount else { throw Failure() }
        guard let kind = food.kind else { return [] }

        let classes = mask.indices
        let (width, count) = (mask.size.width, mask.size.count)
        var sums = [Double](repeating: 0, count: FoodList.classCount)
        var sampled = 0
        scores.withScores { values in
            for y in stride(from: 0, to: mask.size.height, by: 4) {
                for x in stride(from: 0, to: width, by: 4) where Int(classes[y * width + x]) == food.index {
                    let pixel = y * width + x
                    var highest = -Double.infinity
                    for index in 0..<FoodList.classCount {
                        highest = max(highest, Double(values[index * count + pixel]))
                    }
                    var exponentials = [Double](repeating: 0, count: FoodList.classCount)
                    var total = 0.0
                    for index in 0..<FoodList.classCount {
                        exponentials[index] = exp(Double(values[index * count + pixel]) - highest)
                        total += exponentials[index]
                    }
                    for index in 0..<FoodList.classCount {
                        sums[index] += exponentials[index] / total
                    }
                    sampled += 1
                }
            }
        }
        guard sampled > 0 else { return [] }

        return FoodList.foods.indices
            .filter { $0 != food.index && FoodList.foods[$0].kind == kind }
            .sorted { (sums[$0], $1) > (sums[$1], $0) }
            .prefix(5)
            .map { OtherFood(index: $0, thousandths: Int((sums[$0] / Double(sampled) * 1000).rounded())) }
    }

    /// `rank`, wrapped: a failure logs `others.failed` and gives an empty list, so it never fails the estimate.
    public static func ranked(for food: DetectedFood, in mask: FoodMask, scores: ClassScores, log: Log = Log(category: "Capture")) -> [OtherFood] {
        do {
            return try rank(for: food, in: mask, scores: scores)
        } catch {
            log.error("others.failed")
            return []
        }
    }
}
