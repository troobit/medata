import Foundation
import Testing
@testable import Estimation

/// `FoodFinder` (estimation design, Detected foods; requirements 3.3 to 3.7), on synthetic score arrays.
struct FoodFinderTests {
    private let rice = FoodList["white_rice"], pasta = FoodList["pasta"], chicken = FoodList["chicken"], beef = FoodList["beef"], milk = FoodList["milk"]
    private let background = FoodList.background, unknown = FoodList.unknownFood, unsupported = FoodList.unsupportedLiquid

    // MARK: Step 1

    @Test func aTieGoesToTheLowerIndex() {
        var scores = [Float16](repeating: 0, count: FoodList.classCount * 3)
        // Pixel 0: classes 3 and 7 equal and highest. Pixel 1: background. Pixel 2: class 7 alone.
        scores[3 * 3] = 4
        scores[7 * 3] = 4
        scores[FoodList.background * 3 + 1] = 4
        scores[7 * 3 + 2] = 4
        let found = FoodFinder.find(
            top: ClassScores(classes: FoodList.classCount, size: PixelSize(width: 3, height: 1), photo: PixelSize(width: 3, height: 1), scores: scores),
            oblique: nil
        )
        #expect(found.top.indices == [3, UInt8(FoodList.background), 7])
    }

    // MARK: Step 2

    @Test func foodsThatTouchKeepTheirOwnNames() {
        var grid = Grid(width: 14, height: 10)
        grid.fill(x: 0..<8, y: 0..<10, rice)        // 80, along the chicken
        grid.fill(x: 8..<10, y: 0..<10, chicken)    // 20
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: rice) == 80)
        #expect(found.top.count(of: chicken) == 20)
        #expect(found.foods == [DetectedFood(number: 1, index: rice), DetectedFood(number: 2, index: chicken)])
        #expect(found.mergedAwayTop.isEmpty)
    }

    @Test func aListFoodAndAnUnknownFoodThatTouchBothStay() {
        var grid = Grid(width: 10, height: 4)
        grid.fill(x: 0..<7, y: 0..<4, unknown)
        grid.fill(x: 7..<9, y: 0..<4, rice)
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: unknown) == 28)
        #expect(found.top.count(of: rice) == 8)
        #expect(found.foods.map(\.index) == [rice, unknown])
    }

    @Test func aSmallFoodInsideAnotherIsMergedAndTheFoodBesideThemStays() {
        var grid = Grid(width: 20, height: 10)
        grid.fill(x: 0..<10, y: 0..<10, rice)       // 100, less the pasta
        grid.fill(x: 4..<6, y: 4..<6, pasta)        // 4 of 150, inside the rice
        grid.fill(x: 10..<15, y: 0..<10, chicken)   // 50, along the rice
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: rice) == 100)
        #expect(found.top.count(of: chicken) == 50)
        #expect(found.foods.map(\.index) == [rice, chicken])
        #expect(found.mergedAwayTop == [pasta])
    }

    @Test func aFoodAtExactly5PerCentStays() {
        var grid = Grid(width: 20, height: 12)
        grid.fill(x: 0..<5, y: 0..<10, rice)        // 50
        grid.fill(x: 5..<6, y: 0..<5, pasta)        // 5, along the rice
        grid.fill(x: 10..<15, y: 0..<9, chicken)    // 45, apart
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: pasta) == 5)
        #expect(found.foods.map(\.index) == [rice, pasta, chicken])
    }

    @Test func aFoodJustUnder5PerCentIsMergedIntoTheFoodAlongItsBorder() {
        var grid = Grid(width: 20, height: 12)
        grid.fill(x: 0..<5, y: 0..<10, rice)
        grid.fill(x: 5..<6, y: 0..<5, pasta)        // 5 of 101
        grid.fill(x: 10..<15, y: 0..<9, chicken)
        grid.fill(x: 15..<16, y: 0..<1, chicken)    // 46
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: pasta) == 0)
        #expect(found.top.count(of: rice) == 55)
        #expect(found.top.count(of: chicken) == 46)
        #expect(found.mergedAwayTop == [pasta])
    }

    @Test func aSmallFoodInTwoAreasGoesToTwoNeighbours() {
        var grid = Grid(width: 20, height: 10)
        grid.fill(x: 0..<6, y: 0..<8, rice)         // 48
        grid.fill(x: 6..<7, y: 0..<2, pasta)        // 2, beside the rice
        grid.fill(x: 10..<16, y: 0..<8, chicken)    // 48
        grid.fill(x: 16..<17, y: 3..<5, pasta)      // 2, beside the chicken
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: pasta) == 0)
        #expect(found.top.count(of: rice) == 50)
        #expect(found.top.count(of: chicken) == 50)
        #expect(found.top.classIndex(x: 6, y: 1) == rice)
        #expect(found.top.classIndex(x: 16, y: 4) == chicken)
    }

    @Test func anIsolatedSmallAreaStays() {
        var grid = Grid(width: 20, height: 12)
        grid.fill(x: 0..<5, y: 0..<10, rice)        // 50
        grid.fill(x: 7..<12, y: 0..<9, chicken)     // 45
        grid.fill(x: 12..<13, y: 0..<2, chicken)    // 47
        grid.fill(x: 16..<19, y: 5..<6, pasta)      // 3, touching nothing
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: pasta) == 3)
        #expect(found.foods.map(\.index) == [rice, pasta, chicken])
    }

    @Test func aSmallAreaGoesToTheFoodWithTheLongestBorderAndATieToTheLowerIndex() {
        var longest = Grid(width: 20, height: 12)
        longest.fill(x: 0..<4, y: 0..<10, rice)        // 40
        longest.fill(x: 4..<8, y: 0..<10, chicken)     // 40, less the pasta
        longest.fill(x: 4..<5, y: 0..<1, pasta)        // one edge on rice, two on chicken
        longest.fill(x: 12..<16, y: 0..<5, beef)       // 20
        let first = FoodFinder.find(top: longest.scores, oblique: nil)
        #expect(first.top.classIndex(x: 4, y: 0) == chicken)

        var tie = Grid(width: 20, height: 12)
        tie.fill(x: 0..<4, y: 0..<10, chicken)
        tie.fill(x: 5..<9, y: 0..<10, rice)
        tie.fill(x: 4..<5, y: 0..<2, pasta)            // two edges on each
        tie.fill(x: 12..<16, y: 0..<5, beef)
        let second = FoodFinder.find(top: tie.scores, oblique: nil)
        #expect(second.top.classIndex(x: 4, y: 0) == rice)
        #expect(second.top.classIndex(x: 4, y: 1) == rice)
    }

    @Test func aPhotosOnlyFoodIsNeverMerged() {
        var grid = Grid(width: 40, height: 40)
        grid.fill(x: 10..<12, y: 10..<11, pasta)
        grid.fill(x: 30..<31, y: 30..<31, pasta)
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.top.count(of: pasta) == 3)
        #expect(found.foods == [DetectedFood(number: 1, index: pasta)])
        #expect(found.refusal == nil)
    }

    // MARK: Step 3

    @Test func theObliquePhotoTakesTheTopDownPhotosFood() throws {
        let found = FoodFinder.find(top: single(rice).scores, oblique: single(pasta).scores)
        let oblique = try #require(found.oblique)
        #expect(oblique.count(of: rice) == 6 && oblique.count(of: pasta) == 0)
        #expect(found.top.count(of: rice) == 6)
        #expect(found.mergedAwayOblique == [pasta])
        #expect(found.foods.map(\.index) == [rice])
    }

    @Test func aTopDownUnknownFoodWithAListedObliqueFoodGivesBothTheObliques() throws {
        let found = FoodFinder.find(top: single(unknown).scores, oblique: single(pasta).scores)
        #expect(found.top.count(of: pasta) == 6 && found.top.count(of: unknown) == 0)
        #expect(try #require(found.oblique).count(of: pasta) == 6)
        #expect(found.foods == [DetectedFood(number: 1, index: pasta)])
        #expect(found.mergedAwayTop == [unknown])
    }

    @Test func unknownFoodInBothPhotosStaysUnknown() throws {
        let found = FoodFinder.find(top: single(unknown).scores, oblique: single(unknown).scores)
        #expect(found.foods.map(\.index) == [unknown])
        #expect(found.foods[0].kind == nil && found.foods[0].key == nil)
        #expect(try #require(found.oblique).count(of: unknown) == 6)
    }

    @Test func oneFoodInSeparateAreasTakesTheTopDownPhotosFoodToo() throws {
        func twoAreas(_ index: Int) -> Grid {
            var grid = Grid(width: 20, height: 10)
            grid.fill(x: 0..<5, y: 0..<5, index)
            grid.fill(x: 10..<15, y: 0..<5, index)
            return grid
        }
        let found = FoodFinder.find(top: twoAreas(rice).scores, oblique: twoAreas(pasta).scores)
        #expect(found.top.count(of: rice) == 50)
        #expect(try #require(found.oblique).count(of: rice) == 50)
        #expect(found.mergedAwayOblique == [pasta])
    }

    @Test func aPhotoLeftWithOneFoodOnceItsSmallFoodsAreMergedCounts() throws {
        var oblique = Grid(width: 20, height: 10)
        oblique.fill(x: 0..<10, y: 0..<10, pasta)
        oblique.fill(x: 4..<6, y: 4..<6, chicken)   // 4 of 100, inside the pasta
        let found = FoodFinder.find(top: single(rice).scores, oblique: oblique.scores)
        #expect(try #require(found.oblique).count(of: rice) == 100)
        #expect(found.mergedAwayOblique == [pasta, chicken])
    }

    @Test func twoPhotosAreLeftAloneWhereEitherHasTwoFoods() throws {
        var two = Grid(width: 20, height: 10)
        two.fill(x: 0..<5, y: 0..<5, pasta)
        two.fill(x: 5..<10, y: 0..<5, chicken)      // along the pasta

        let oblique = FoodFinder.find(top: single(rice).scores, oblique: two.scores)
        let mask = try #require(oblique.oblique)
        #expect(mask.count(of: pasta) == 25 && mask.count(of: chicken) == 25)
        #expect(oblique.foods.map(\.index) == [rice])
        #expect(oblique.mergedAwayOblique.isEmpty)

        let top = FoodFinder.find(top: two.scores, oblique: single(rice).scores)
        #expect(top.top.count(of: pasta) == 25 && top.top.count(of: chicken) == 25)
        #expect(try #require(top.oblique).count(of: rice) == 6)
        #expect(top.foods.map(\.index) == [pasta, chicken])
    }

    // MARK: Steps 4 and 5

    @Test func foodsAreNumberedFromOneByFoodListIndexWithUnknownFoodLast() {
        var grid = Grid(width: 40, height: 6)
        grid.fill(x: 0..<5, y: 0..<5, unknown)
        grid.fill(x: 10..<15, y: 0..<5, milk)
        grid.fill(x: 20..<25, y: 0..<5, pasta)
        grid.fill(x: 30..<35, y: 0..<5, rice)
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.foods == [
            DetectedFood(number: 1, index: rice), DetectedFood(number: 2, index: pasta),
            DetectedFood(number: 3, index: milk), DetectedFood(number: 4, index: unknown),
        ])
        #expect(found.foods.map(\.kind) == [.solid, .solid, .liquid, nil])
        #expect(found.foods.map(\.key) == ["white_rice", "pasta", "milk", nil])
        #expect(!found.unsupportedLiquidSeen)
    }

    @Test func unsupportedLiquidGivesNoFoodAndIsNoted() {
        var grid = Grid(width: 20, height: 10)
        grid.fill(x: 0..<3, y: 0..<3, rice)
        grid.fill(x: 3..<20, y: 0..<10, unsupported)   // far larger than the rice, and touching it
        let found = FoodFinder.find(top: grid.scores, oblique: nil)
        #expect(found.foods == [DetectedFood(number: 1, index: rice)])
        #expect(found.unsupportedLiquidSeen)
        #expect(found.top.count(of: unsupported) == 170)
        #expect(found.top.count(of: rice) == 9)
        #expect(found.mergedAwayTop.isEmpty)
    }

    @Test func noFoodAreaInTheTopDownPhotoIsNoFood() {
        var top = Grid(width: 10, height: 10)
        top.fill(x: 0..<4, y: 0..<4, unsupported)
        let found = FoodFinder.find(top: top.scores, oblique: single(rice).scores)
        #expect(found.refusal == .noFood)
        #expect(found.foods.isEmpty)
        #expect(found.unsupportedLiquidSeen)

        #expect(FoodFinder.find(top: Grid(width: 4, height: 4).scores, oblique: nil).refusal == .noFood)
        #expect(FoodFinder.find(top: single(rice).scores, oblique: Grid(width: 4, height: 4).scores).refusal == nil)
    }

    @Test func theSameInputGivesByteEqualMasks() throws {
        var grid = Grid(width: 20, height: 10)
        grid.fill(x: 0..<6, y: 0..<8, rice)
        grid.fill(x: 6..<7, y: 0..<2, pasta)
        grid.fill(x: 10..<16, y: 0..<8, chicken)
        grid.fill(x: 16..<17, y: 3..<5, pasta)
        let first = FoodFinder.find(top: grid.scores, oblique: grid.scores)
        let second = FoodFinder.find(top: grid.scores, oblique: grid.scores)
        #expect(first.top.classes == second.top.classes)
        #expect(first.oblique?.classes == second.oblique?.classes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(first) == encoder.encode(second))
        #expect(try JSONDecoder().decode(FoundFoods.self, from: encoder.encode(first)) == first)
    }

    @Test func aMaskIsAtTheScoresResolutionAndMapsToThePhotoByOneScale() {
        var grid = Grid(width: 8, height: 6)
        grid.fill(x: 2..<4, y: 2..<4, rice)
        let scores = ClassScores(classes: FoodList.classCount, size: grid.size, photo: PixelSize(width: 32, height: 24), scores: grid.scores.scores)
        let mask = FoodFinder.find(top: scores, oblique: nil).top
        #expect(mask.size == grid.size)
        #expect(mask.photo == PixelSize(width: 32, height: 24))
        #expect(mask.scale == 4)
        #expect(mask.classes.count == 48)
    }

    // MARK: Refusal reasons

    @Test func everyRefusalReasonHasItsStageItsRemoteRuleAndThePhotoRetryReturnsTo() {
        let table: [(RefusalReason, RefusalReason.Stage, Bool, PhotoRole)] = [
            (.tooTilted, .capture, false, .oblique), (.trackingLost, .capture, false, .oblique),
            (.noFood, .estimate, false, .topDown), (.noSurface, .estimate, true, .topDown),
            (.unevenSurface, .estimate, true, .topDown), (.noScale, .estimate, true, .topDown),
            (.noCard, .estimate, true, .topDown), (.noVolume, .estimate, true, .topDown),
        ]
        #expect(table.map(\.0) == RefusalReason.allCases)
        for (reason, stage, remote, retakes) in table {
            #expect(reason.stage == stage)
            #expect(reason.allowsRemoteWithoutVolumes == remote)
            #expect(reason.retakes == retakes)
        }
    }

    /// One food in one area.
    private func single(_ index: Int) -> Grid {
        var grid = Grid(width: 6, height: 4)
        grid.fill(x: 1..<4, y: 1..<3, index)
        return grid
    }
}

extension FoodList {
    /// The class number of a food the test names.
    static subscript(key: String) -> Int {
        index(of: key)!
    }
}

/// A photo's classes drawn by hand, as the scores a segmenter would give for them.
struct Grid {
    let size: PixelSize
    var classes: [Int]

    init(width: Int, height: Int) {
        size = PixelSize(width: width, height: height)
        classes = [Int](repeating: FoodList.background, count: width * height)
    }

    mutating func fill(x: Range<Int>, y: Range<Int>, _ index: Int) {
        for row in y {
            for column in x {
                classes[row * size.width + column] = index
            }
        }
    }

    /// 5 for the pixel's class and 0 for every other.
    var scores: ClassScores {
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for (pixel, index) in classes.enumerated() {
            values[index * size.count + pixel] = 5
        }
        return ClassScores(classes: FoodList.classCount, size: size, photo: size, scores: values)
    }

    var mask: FoodMask {
        FoodMask(size: size, photo: size, classes: classes.map { UInt8($0) })
    }
}
