import Foundation
@testable import Estimation
@testable import MedataTools

/// Gives the disc of `TestSegmenter` in upright bands of equal width, one for each class.
struct SplitSegmenter: SegmenterModel {
    let identity = ModelIdentity(source: .bundled, version: "seg-1")
    let foodListVersion = FoodList.version
    /// Of the mask too, so a pixel of it can be made smaller than a cell of the estimator's grid.
    var inputSide = TestCapture.size.width
    var foods: [Int]

    func scores(for input: LetterboxedImage) async throws -> ClassScores {
        let size = input.content
        let disc = StubDisc(in: size)
        let columns = (0..<size.width).filter { column in (0..<size.height).contains { disc.reach(x: column, y: $0) <= 1 } }
        var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let band = (x - columns[0]) * foods.count / columns.count
                let food = disc.reach(x: x, y: y) <= 1 ? foods[band] : FoodList.background
                scores[food * size.count + y * size.width + x] = 10
            }
        }
        return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
    }
}
