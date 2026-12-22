import Foundation
import Testing
@testable import Estimation

/// Detected foods: class per pixel, one region, small foods, two photos, numbering and the `noFood`
/// refusal (3.1, 3.3 to 3.7, 3.9, 7.1; estimation design, Detected foods).
struct FoodFinderTests {
    typealias S = Scores

    @Test func tiesGoToTheLowerIndex() {
        let scores = S.vectors(width: 2, height: 1) { x, _ in
            var vector = [Float16](repeating: 0, count: FoodList.classCount)
            if x == 0 {
                (vector[S.pasta], vector[S.brownRice]) = (5, 5)
            } else {
                (vector[S.background], vector[S.rice]) = (5, 5)
            }
            return vector
        }
        // Step 1 alone: the class of each pixel.
        #expect(FoodFinder.classPerPixel(scores).classes == [UInt8(S.brownRice), UInt8(S.rice)])
        // Step 2 then gives both pixels one food, the lower index of two with as many pixels.
        #expect(FoodFinder.find(top: scores, oblique: nil).top.classes == [UInt8(S.rice), UInt8(S.rice)])
    }

    /// Region A is the first `a` pixels of a 40 × 5 block, rice then chicken; region B, two rows
    /// below, is `b` pixels of pasta.
    static func twoRegions(rice: Int, chicken: Int, pasta: Int) -> ClassScores {
        S.classes(width: 40, height: 8) { x, y in
            let index = y * 40 + x
            if y < 5 { return index < rice ? S.rice : index < rice + chicken ? S.chicken : S.background }
            return y == 7 && x < pasta ? S.pasta : S.background
        }
    }

    @Test func oneRegionOfExactlyNinetyPercentTakesOneFood() {
        let found = FoodFinder.find(top: Self.twoRegions(rice: 100, chicken: 80, pasta: 20), oblique: nil)
        #expect(S.counts(found.top) == [S.rice: 200, S.background: 120])
        #expect(found.foods == [DetectedFood(number: 1, classIndex: S.rice)])
        #expect(found.merged == [
            MergedClass(photo: .topDown, from: S.pasta, into: S.rice), MergedClass(photo: .topDown, from: S.chicken, into: S.rice),
        ])
    }

    @Test func oneRegionJustUnderNinetyPercentKeepsItsFoods() {
        let found = FoodFinder.find(top: Self.twoRegions(rice: 100, chicken: 79, pasta: 20), oblique: nil)
        #expect(S.counts(found.top) == [S.rice: 100, S.chicken: 79, S.pasta: 20, S.background: 121])
        #expect(found.foods.map(\.classIndex) == [S.rice, S.pasta, S.chicken])
        #expect(found.merged.isEmpty)
    }

    @Test func theOneFoodIsTheListFoodWithMostPixelsOrUnknownWhereThereIsNone() {
        let tied = S.classes(width: 10, height: 2) { x, y in y == 0 ? (x < 5 ? S.chicken : S.pasta) : S.unknown }
        #expect(FoodFinder.find(top: tied, oblique: nil).foods.map(\.classIndex) == [S.pasta])
        let unknown = S.classes(width: 10, height: 2) { _, y in y == 0 ? S.unknown : S.background }
        #expect(FoodFinder.find(top: unknown, oblique: nil).foods.map(\.classIndex) == [S.unknown])
    }

    /// Rice and a little chicken touching it in one region; pasta in another.
    static func smallChicken(chicken: Int, pasta: Int) -> ClassScores {
        S.classes(width: 60, height: 4) { x, y in
            switch (x, y) {
            case (0..<25, 0..<2): S.rice
            case (25..<(25 + chicken), 0): S.chicken
            case (_, 3) where x < pasta: S.pasta
            default: S.background
            }
        }
    }

    @Test func aFoodAtExactlyFivePercentStays() {
        let found = FoodFinder.find(top: Self.smallChicken(chicken: 5, pasta: 45), oblique: nil)
        #expect(S.counts(found.top)[S.chicken] == 5)
        #expect(found.merged.isEmpty)
    }

    @Test func aFoodJustUnderFivePercentIsMergedIntoItsNeighbour() {
        let found = FoodFinder.find(top: Self.smallChicken(chicken: 5, pasta: 46), oblique: nil)
        #expect(S.counts(found.top)[S.chicken] == nil)
        #expect(S.counts(found.top)[S.rice] == 55)
        #expect(found.merged == [MergedClass(photo: .topDown, from: S.chicken, into: S.rice)])
        #expect(found.foods.map(\.classIndex) == [S.rice, S.pasta])
    }

    @Test func aSmallFoodInTwoAreasGoesToTwoNeighbours() {
        // Rice on the left, pasta on the right, a 2 × 2 piece of chicken in each.
        let scores = S.classes(width: 22, height: 10) { x, y in
            switch (x, y) {
            case (8...9, 0...1), (12...13, 8...9): S.chicken
            case (0..<10, _): S.rice
            case (12..<22, _): S.pasta
            default: S.background
            }
        }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(S.counts(found.top) == [S.rice: 100, S.pasta: 100, S.background: 20])
        #expect(found.merged == [
            MergedClass(photo: .topDown, from: S.chicken, into: S.rice), MergedClass(photo: .topDown, from: S.chicken, into: S.pasta),
        ])
    }

    @Test func anIsolatedSmallAreaStays() {
        let scores = S.classes(width: 30, height: 10) { x, y in
            switch (x, y) {
            case (0..<10, _): S.rice
            case (12..<22, _): S.pasta
            case (25...26, 0...1): S.chicken
            default: S.background
            }
        }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(S.counts(found.top)[S.chicken] == 4)
        #expect(found.foods.map(\.classIndex) == [S.rice, S.pasta, S.chicken])
        #expect(found.merged.isEmpty)
    }

    @Test func aPhotosOnlyFoodIsNeverMergedAway() {
        let scores = S.classes(width: 50, height: 50) { x, y in x == 20 && y < 3 ? S.chicken : S.background }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(S.counts(found.top)[S.chicken] == 3)
        #expect(found.foods == [DetectedFood(number: 1, classIndex: S.chicken)])
        #expect(found.refusal == nil)
    }

    static func blob(_ food: Int) -> ClassScores {
        S.classes(width: 12, height: 12) { x, y in (3..<9).contains(x) && (3..<9).contains(y) ? food : S.background }
    }

    @Test func theObliquePhotoTakesTheTopDownPhotosFood() throws {
        let found = FoodFinder.find(top: Self.blob(S.rice), oblique: Self.blob(S.chicken))
        let oblique = try #require(found.oblique)
        #expect(S.counts(oblique) == [S.rice: 36, S.background: 108])
        #expect(found.foods.map(\.classIndex) == [S.rice])
    }

    @Test func anUnknownTopDownFoodWithAListedObliqueFoodGivesBothTheObliques() throws {
        let found = FoodFinder.find(top: Self.blob(S.unknown), oblique: Self.blob(S.chicken))
        #expect(S.counts(found.top) == [S.chicken: 36, S.background: 108])
        #expect(S.counts(try #require(found.oblique)) == [S.chicken: 36, S.background: 108])
        #expect(found.foods.map(\.classIndex) == [S.chicken])
    }

    @Test func noFoodIsTakenAcrossPhotosWhenATopDownPhotoHasSeveral() throws {
        let found = FoodFinder.find(top: Self.twoRegions(rice: 100, chicken: 79, pasta: 20), oblique: Self.blob(S.whiteBread))
        #expect(S.counts(try #require(found.oblique))[S.whiteBread] == 36)
    }

    @Test func foodsAreNumberedByFoodListIndexWithUnknownLast() {
        let scores = S.classes(width: 40, height: 1) { x, _ in
            switch x {
            case 0..<5: S.unknown
            case 10..<15: S.water
            case 20..<25: S.pasta
            case 30..<35: S.rice
            default: S.background
            }
        }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(found.foods == [
            DetectedFood(number: 1, classIndex: S.rice), DetectedFood(number: 2, classIndex: S.pasta),
            DetectedFood(number: 3, classIndex: S.water), DetectedFood(number: 4, classIndex: S.unknown),
        ])
    }

    @Test func unsupportedLiquidGivesNoFoodAndIsSeen() {
        let scores = S.classes(width: 20, height: 1) { x, _ in x < 5 ? S.rice : x > 10 ? S.liquid : S.background }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(found.foods.map(\.classIndex) == [S.rice])
        #expect(found.unsupportedLiquidSeen)
        #expect(S.counts(found.top)[S.liquid] == 9)
        #expect(!FoodFinder.find(top: Self.blob(S.rice), oblique: nil).unsupportedLiquidSeen)
    }

    @Test func aTopDownPhotoWithNoFoodAreaIsRefusedForNoFood() {
        let scores = S.classes(width: 10, height: 10) { x, _ in x < 3 ? S.liquid : S.background }
        let found = FoodFinder.find(top: scores, oblique: Self.blob(S.rice))
        #expect(found.refusal == .noFood)
        #expect(found.foods.isEmpty)
        #expect(FoodFinder.find(top: Self.blob(S.rice), oblique: nil).refusal == nil)
    }

    @Test func theSameInputGivesByteEqualMasks() throws {
        let top = Self.twoRegions(rice: 100, chicken: 79, pasta: 20)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(FoodFinder.find(top: top, oblique: Self.blob(S.chicken)))
        let second = try encoder.encode(FoodFinder.find(top: top, oblique: Self.blob(S.chicken)))
        #expect(first == second)
    }

    @Test func theMaskIsAtTheScoresResolutionWithTheirScale() {
        let scores = S.classes(width: 12, height: 9, scale: 2.5) { _, _ in S.rice }
        let found = FoodFinder.find(top: scores, oblique: nil)
        #expect(found.top.size == PixelSize(width: 12, height: 9))
        #expect(found.top.scale == 2.5)
    }
}

/// Up to five other foods of the same kind for each detected food (3.8; estimation design, Other foods).
struct OtherFoodsTests {
    typealias S = Scores

    /// Every pixel scores rice 5, brown rice 4, pasta and white bread 3, and the classes that must
    /// never be ranked higher still.
    static let vector: [Float16] = {
        var vector = [Float16](repeating: 0, count: FoodList.classCount)
        vector[S.rice] = 5
        vector[S.brownRice] = 4
        (vector[S.pasta], vector[S.whiteBread]) = (3, 3)
        vector[S.milk] = 4.5
        (vector[S.background], vector[S.unknown], vector[S.liquid]) = (4.8, 4.7, 4.6)
        return vector
    }()

    static func softmax(_ vector: [Float16]) -> [Double] {
        let exps = vector.map { exp(Double($0) - 5) }
        let sum = exps.reduce(0, +)
        return exps.map { $0 / sum }
    }

    @Test func fiveAtMostOfTheSameKindTheFoodItselfExcludedTiesToTheLowerIndex() throws {
        let scores = S.vectors(width: 8, height: 8) { _, _ in Self.vector }
        let mask = S.mask(width: 8, height: 8) { _, _ in S.rice }
        let others = try OtherFoods.rank(food: S.rice, mask: mask, scores: scores)
        let p = Self.softmax(Self.vector)
        let thousandths = { (index: Int) in Int((p[index] * 1000).rounded()) }
        #expect(others == [
            OtherFood(classIndex: S.brownRice, thousandths: thousandths(S.brownRice)),
            OtherFood(classIndex: S.pasta, thousandths: thousandths(S.pasta)),
            OtherFood(classIndex: S.whiteBread, thousandths: thousandths(S.whiteBread)),
            OtherFood(classIndex: 4, thousandths: thousandths(4)),
            OtherFood(classIndex: 5, thousandths: thousandths(4)),
        ])
    }

    @Test func aLiquidRanksOnlyLiquids() throws {
        var vector = Self.vector
        (vector[S.water], vector[S.milk]) = (2, 6)
        let scores = S.vectors(width: 4, height: 4) { _, _ in vector }
        let mask = S.mask(width: 4, height: 4) { _, _ in S.milk }
        let others = try OtherFoods.rank(food: S.milk, mask: mask, scores: scores)
        #expect(others.map(\.classIndex) == [S.water, 26, 27, 29, 30])
    }

    @Test func onlyEveryFourthPixelOfTheFoodsOwnAreaIsRead() throws {
        // Pasta scores highest off the grid of sampled pixels and on chicken's pixels; neither is read.
        let scores = S.vectors(width: 16, height: 16) { x, y in
            var vector = Self.vector
            if !(x.isMultiple(of: 4) && y.isMultiple(of: 4)) || y >= 8 { vector[S.pasta] = 9 }
            return vector
        }
        let mask = S.mask(width: 16, height: 16) { _, y in y < 8 ? S.rice : S.chicken }
        let others = try OtherFoods.rank(food: S.rice, mask: mask, scores: scores)
        #expect(others.first?.classIndex == S.brownRice)
    }

    @Test func unknownFoodHasNoOtherFoods() throws {
        let scores = S.vectors(width: 4, height: 4) { _, _ in Self.vector }
        let mask = S.mask(width: 4, height: 4) { _, _ in S.unknown }
        #expect(try OtherFoods.rank(food: S.unknown, mask: mask, scores: scores).isEmpty)
    }

    @Test func aThrownErrorGivesAnEmptyListAndALogLine() {
        let lines = LogLines()
        let scores = S.vectors(width: 8, height: 8) { _, _ in Self.vector }
        let mask = S.mask(width: 4, height: 4) { _, _ in S.rice }
        #expect(throws: (any Error).self) { try OtherFoods.rank(food: S.rice, mask: mask, scores: scores) }
        #expect(OtherFoods.ranked(food: S.rice, mask: mask, scores: scores, log: lines.log).isEmpty)
        #expect(lines.all == ["event=others.failed"])
    }
}

/// Outlines and badge points of a food's areas (9.2; estimation design, Outlines).
struct OutlinesTests {
    typealias S = Scores

    @Test func aRectangleIsOneClosedPathAlongItsEdgesWithItsBadgeAtTheCentre() {
        let mask = S.mask(width: 8, height: 6) { x, y in (1...5).contains(x) && (1...3).contains(y) ? S.rice : S.background }
        let areas = Outlines.areas(of: S.rice, in: mask)
        #expect(areas.count == 1)
        #expect(areas[0].path == [PixelPoint(x: 1, y: 1), PixelPoint(x: 6, y: 1), PixelPoint(x: 6, y: 4), PixelPoint(x: 1, y: 4)])
        #expect(areas[0].badge == PixelPoint(x: 3.5, y: 2.5))
    }

    @Test func eachConnectedAreaHasItsOwnClosedPathAndABadgeInsideIt() {
        let mask = S.mask(width: 12, height: 8) { x, y in
            switch (x, y) {
            case (0...3, 0...2), (7...10, 3...7), (5, 0): S.rice
            case (6, 1): S.rice   // diagonal to (5, 0): the same area
            default: x == 11 && y == 0 ? S.pasta : S.background
            }
        }
        let areas = Outlines.areas(of: S.rice, in: mask)
        #expect(areas.count == 3)
        for area in areas {
            #expect(Self.isClosedAlongPixelEdges(area.path))
            #expect(mask.classAt(x: Int(area.badge.x), y: Int(area.badge.y)) == S.rice)
        }
        // The diagonal pair is traced round both pixels, meeting at their shared corner.
        #expect(areas[1].path == [
            PixelPoint(x: 5, y: 0), PixelPoint(x: 6, y: 0), PixelPoint(x: 6, y: 1), PixelPoint(x: 7, y: 1),
            PixelPoint(x: 7, y: 2), PixelPoint(x: 6, y: 2), PixelPoint(x: 6, y: 1), PixelPoint(x: 5, y: 1),
        ])
        #expect(Outlines.areas(of: S.pasta, in: mask).count == 1)
    }

    @Test func theBadgeIsTheInsidePointFarthestFromTheEdge() {
        // An L: a 7 × 7 square with a 2-pixel arm; the badge stays in the square.
        let mask = S.mask(width: 16, height: 9) { x, y in
            (1...7).contains(x) && (1...7).contains(y) || (8...15).contains(x) && (6...7).contains(y) ? S.rice : S.background
        }
        let areas = Outlines.areas(of: S.rice, in: mask)
        #expect(areas.count == 1)
        #expect(areas[0].badge == PixelPoint(x: 4.5, y: 4.5))
    }

    @Test func aClassWithNoPixelsGivesNoPath() {
        let mask = S.mask(width: 4, height: 4) { _, _ in S.rice }
        #expect(Outlines.areas(of: S.pasta, in: mask).isEmpty)
    }

    /// Each step, the last to the first included, runs along one axis.
    static func isClosedAlongPixelEdges(_ path: [PixelPoint]) -> Bool {
        path.count >= 4 && path.indices.allSatisfy { index in
            let (a, b) = (path[index], path[(index + 1) % path.count])
            return (a.x == b.x) != (a.y == b.y)
        }
    }
}

/// The closed table of refusals (7.1; estimation design, The volume step).
struct RefusalReasonTests {
    @Test(arguments: [
        (RefusalReason.tooTilted, RefusalReason.Stage.capture, false, PhotoRole.oblique),
        (.trackingLost, .capture, false, .oblique),
        (.noFood, .estimate, false, .topDown),
        (.noSurface, .estimate, true, .topDown),
        (.unevenSurface, .estimate, true, .topDown),
        (.noScale, .estimate, true, .topDown),
        (.noCard, .estimate, true, .topDown),
        (.noVolume, .estimate, true, .topDown),
    ])
    func eachReasonHasItsStageRemoteRuleAndRetake(reason: RefusalReason, stage: RefusalReason.Stage, remote: Bool, retakes: PhotoRole) {
        #expect(reason.stage == stage)
        #expect(reason.allowsRemoteWithoutVolumes == remote)
        #expect(reason.retakes == retakes)
    }

    @Test func theTableHasEightReasons() {
        #expect(RefusalReason.allCases.count == 8)
    }
}
