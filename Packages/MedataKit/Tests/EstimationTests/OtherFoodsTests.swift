import Foundation
import Platform
import Synchronization
import Testing
@testable import Estimation

/// `OtherFoods` (3.8) and `Outlines` (9.2).
struct OtherFoodsTests {
    private let rice = DetectedFood(number: 1, index: 0)
    private let size = PixelSize(width: 8, height: 8)

    /// Every pixel is rice, with the same scores at every pixel.
    private func scores(_ byClass: [Int: Float16], elsewhere: [Int: Float16]? = nil) -> ClassScores {
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let sampled = x % 4 == 0 && y % 4 == 0
                for (index, score) in (sampled ? byClass : elsewhere ?? byClass) {
                    values[index * size.count + y * size.width + x] = score
                }
            }
        }
        return ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: values)
    }

    private var riceMask: FoodMask {
        FoodMask(size: size, photo: size, classes: [UInt8](repeating: 0, count: size.count))
    }

    @Test func fiveAtMostOfTheSameKindWithoutTheFoodItselfBackgroundOrTheSpecialClasses() throws {
        // Seven other solids, a liquid, background and both special classes, all scored.
        let byClass: [Int: Float16] = [
            0: 6, 1: 4, 2: 3, 3: 2, 5: 1.5, 7: 1, 8: 0.5, 9: 0.25,
            FoodList["water"]: 5, FoodList.background: 5.5, FoodList.unknownFood: 5.25, FoodList.unsupportedLiquid: 5.75,
        ]
        let others = try OtherFoods.rank(for: rice, in: riceMask, scores: scores(byClass))
        #expect(others.map(\.index) == [1, 2, 3, 5, 7])
        #expect(others.map(\.key) == ["brown_rice", "pasta", "white_bread", "boiled_potato", "chips"])
    }

    @Test func meansAreInThousandths() throws {
        let byClass: [Int: Float16] = [0: 2, 1: 2]
        let others = try OtherFoods.rank(for: rice, in: riceMask, scores: scores(byClass))
        // Two classes at 2 and the rest at 0.
        let expected = exp(2.0) / (2 * exp(2.0) + Double(FoodList.classCount - 2))
        #expect(others.first == OtherFood(index: 1, thousandths: Int((expected * 1000).rounded())))
        #expect(others.count == 5)
    }

    @Test func aTieGoesToTheLowerIndex() throws {
        let byClass: [Int: Float16] = [0: 6, 9: 3, 4: 3, 12: 3, 2: 1]
        let others = try OtherFoods.rank(for: rice, in: riceMask, scores: scores(byClass))
        #expect(others.map(\.index).prefix(4) == [4, 9, 12, 2])
    }

    @Test func aLiquidIsRankedAgainstLiquidsOnly() throws {
        let (milk, water, beer) = (FoodList["milk"], FoodList["water"], FoodList["beer"])
        let mask = FoodMask(size: size, photo: size, classes: [UInt8](repeating: UInt8(milk), count: size.count))
        let others = try OtherFoods.rank(for: DetectedFood(number: 1, index: milk), in: mask, scores: scores([milk: 6, 0: 5, water: 3, beer: 4]))
        #expect(others.count == 5)
        #expect(others.allSatisfy { FoodList.kind(of: $0.index) == .liquid && $0.index != milk })
        #expect(others.map(\.index).prefix(2) == [beer, water])
    }

    @Test func onlyEveryFourthPixelInBothAxesIsRead() throws {
        let others = try OtherFoods.rank(for: rice, in: riceMask, scores: scores([0: 6, 1: 4], elsewhere: [0: 6, 2: 9]))
        #expect(others.first?.index == 1)
        #expect(others.first { $0.index == 2 }?.thousandths == others.first { $0.index == 3 }?.thousandths)
    }

    @Test func onlyTheFoodsOwnAreaIsRead() throws {
        var classes = [UInt8](repeating: UInt8(FoodList.background), count: size.count)
        classes[4] = 0   // the sampled pixel (4, 0)
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        values[2 * size.count + 4] = 5                    // pasta, on the rice
        values[3 * size.count] = 9                        // bread, on the background at (0, 0)
        let others = try OtherFoods.rank(
            for: rice, in: FoodMask(size: size, photo: size, classes: classes),
            scores: ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: values)
        )
        #expect(others.first?.index == 2)
    }

    @Test func unknownFoodAndAFoodWithNoSampledPixelHaveNone() throws {
        #expect(try OtherFoods.rank(for: DetectedFood(number: 1, index: FoodList.unknownFood), in: riceMask, scores: scores([0: 6])).isEmpty)
        var classes = [UInt8](repeating: UInt8(FoodList.background), count: size.count)
        classes[1] = 0
        #expect(try OtherFoods.rank(for: rice, in: FoodMask(size: size, photo: size, classes: classes), scores: scores([0: 6])).isEmpty)
    }

    @Test func aThrownErrorGivesAnEmptyListAndIsLogged() {
        let other = PixelSize(width: 4, height: 4)
        let mismatched = ClassScores(classes: FoodList.classCount, size: other, photo: other, scores: [Float16](repeating: 0, count: FoodList.classCount * 16))
        #expect(throws: OtherFoods.Failure.self) { try OtherFoods.rank(for: rice, in: riceMask, scores: mismatched) }

        let lines = Mutex<[String]>([])
        let log = Log(category: "Capture") { _, line in lines.withLock { $0.append(line) } }
        #expect(OtherFoods.ranked(for: rice, in: riceMask, scores: mismatched, log: log).isEmpty)
        #expect(lines.withLock { $0 } == ["event=others.failed"])
    }

    // MARK: Outlines

    @Test func eachConnectedAreaHasOneClosedPathAndABadgePointInsideIt() {
        var grid = Grid(width: 8, height: 8)
        grid.fill(x: 1..<3, y: 1..<4, 0)
        grid.fill(x: 5..<6, y: 6..<7, 0)
        grid.fill(x: 5..<7, y: 1..<2, 2)
        let areas = Outlines.areas(of: 0, in: grid.mask)
        #expect(areas.count == 2)
        #expect(areas[0].path == [PixelPoint(x: 1, y: 1), PixelPoint(x: 3, y: 1), PixelPoint(x: 3, y: 4), PixelPoint(x: 1, y: 4)])
        #expect(areas[1].path == [PixelPoint(x: 5, y: 6), PixelPoint(x: 6, y: 6), PixelPoint(x: 6, y: 7), PixelPoint(x: 5, y: 7)])
        #expect(areas[1].badge == PixelPoint(x: 5.5, y: 6.5))
        #expect(grid.mask.classIndex(x: Int(areas[0].badge.x), y: Int(areas[0].badge.y)) == 0)
    }

    @Test func theBadgeIsThePointFarthestFromTheAreasEdge() {
        var grid = Grid(width: 12, height: 9)
        grid.fill(x: 1..<3, y: 1..<2, 0)   // a thin arm
        grid.fill(x: 3..<8, y: 1..<6, 0)   // a 5 × 5 block
        let areas = Outlines.areas(of: 0, in: grid.mask)
        #expect(areas.count == 1)
        #expect(areas[0].badge == PixelPoint(x: 5.5, y: 3.5))
        #expect(areas[0].path == [
            PixelPoint(x: 1, y: 1), PixelPoint(x: 8, y: 1), PixelPoint(x: 8, y: 6), PixelPoint(x: 3, y: 6),
            PixelPoint(x: 3, y: 2), PixelPoint(x: 1, y: 2),
        ])
    }

    @Test func pixelsThatTouchAtACornerAreOneArea() {
        var grid = Grid(width: 4, height: 4)
        grid.fill(x: 0..<1, y: 0..<1, 0)
        grid.fill(x: 1..<2, y: 1..<2, 0)
        let areas = Outlines.areas(of: 0, in: grid.mask)
        #expect(areas.count == 1)
        #expect(areas[0].path == [
            PixelPoint(x: 0, y: 0), PixelPoint(x: 1, y: 0), PixelPoint(x: 1, y: 1), PixelPoint(x: 2, y: 1),
            PixelPoint(x: 2, y: 2), PixelPoint(x: 1, y: 2), PixelPoint(x: 1, y: 1), PixelPoint(x: 0, y: 1),
        ])
    }

    @Test func pathsAndBadgesAreInPhotoPixels() {
        var grid = Grid(width: 4, height: 4)
        grid.fill(x: 1..<2, y: 1..<3, 0)
        let mask = FoodMask(size: grid.size, photo: PixelSize(width: 12, height: 12), classes: grid.classes.map { UInt8($0) })
        let areas = Outlines.areas(of: 0, in: mask)
        #expect(areas[0].path == [PixelPoint(x: 3, y: 3), PixelPoint(x: 6, y: 3), PixelPoint(x: 6, y: 9), PixelPoint(x: 3, y: 9)])
        #expect(areas[0].badge == PixelPoint(x: 4.5, y: 4.5))
    }

    @Test func aClassWithNoPixelsGivesNoPath() {
        var grid = Grid(width: 4, height: 4)
        grid.fill(x: 1..<2, y: 1..<3, 0)
        #expect(Outlines.areas(of: 2, in: grid.mask).isEmpty)
    }
    @Test func classesTracedTogetherAreOneAreaWhereTheyTouchAndTwoWhereTheyAreApart() {
        var grid = Grid(width: 8, height: 8)
        grid.fill(x: 1..<3, y: 1..<3, 0)
        grid.fill(x: 3..<5, y: 1..<3, 2)
        let touching = Outlines.areas(of: [0, 2], in: grid.mask)
        #expect(touching.map(\.path) == [[PixelPoint(x: 1, y: 1), PixelPoint(x: 5, y: 1), PixelPoint(x: 5, y: 3), PixelPoint(x: 1, y: 3)]])

        grid.fill(x: 3..<4, y: 1..<3, 1)
        #expect(Outlines.areas(of: [0, 2], in: grid.mask) == Outlines.areas(of: 0, in: grid.mask) + Outlines.areas(of: 2, in: grid.mask))
        #expect(Outlines.areas(of: [0], in: grid.mask) == Outlines.areas(of: 0, in: grid.mask))
        #expect(Outlines.areas(of: [], in: grid.mask).isEmpty)
    }
}
