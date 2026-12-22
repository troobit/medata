import Foundation
@testable import Estimation

/// Synthetic segmenter output for the food-finding tests.
enum Scores {
    static let rice = 0, brownRice = 1, pasta = 2, whiteBread = 3, chicken = 8, water = 25, milk = 28
    static let background = FoodList.background, unknown = FoodList.unknownFood, liquid = FoodList.unsupportedLiquid

    /// Each pixel's class scores 5 and every other class 0.
    static func classes(width: Int, height: Int, scale: Double = 1, _ classAt: (Int, Int) -> Int) -> ClassScores {
        vectors(width: width, height: height, scale: scale) { x, y in
            var vector = [Float16](repeating: 0, count: FoodList.classCount)
            vector[classAt(x, y)] = 5
            return vector
        }
    }

    /// `vector(x, y)` gives a pixel's score for every class.
    static func vectors(width: Int, height: Int, scale: Double = 1, _ vector: (Int, Int) -> [Float16]) -> ClassScores {
        let size = PixelSize(width: width, height: height)
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<height {
            for x in 0..<width {
                for (index, score) in vector(x, y).enumerated() {
                    values[(index * height + y) * width + x] = score
                }
            }
        }
        return ClassScores(size: size, classCount: FoodList.classCount, scale: scale, values: values)
    }

    /// A mask of the classes `classAt` gives.
    static func mask(width: Int, height: Int, _ classAt: (Int, Int) -> Int) -> FoodMask {
        let size = PixelSize(width: width, height: height)
        return FoodMask(size: size, scale: 1, classes: (0..<size.count).map { UInt8(classAt($0 % width, $0 / width)) })
    }

    /// How many pixels of a mask hold each class.
    static func counts(_ mask: FoodMask) -> [Int: Int] {
        mask.classes.reduce(into: [:]) { $0[Int($1), default: 0] += 1 }
    }
}
