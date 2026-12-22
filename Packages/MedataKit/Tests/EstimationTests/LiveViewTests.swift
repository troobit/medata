import Foundation
import Testing
@testable import Estimation

/// What the live camera measures and how often (1.4, 1.5, 14.1): the distance to the food, the live
/// segmenter's schedule and the telemetry's rate.
struct LiveViewTests {
    /// A 100 × 80 photo looking straight down from 350 mm above the plane y = 0.
    static let lens = LensParameters(fx: 100, fy: 100, cx: 50, cy: 40, size: PixelSize(width: 100, height: 80))
    static let pose = Poses.down(at: [0, 350, 0])
    static let rice = UInt8(FoodList.keys.firstIndex(of: "white_rice")!)
    static let background = UInt8(FoodList.background)

    /// A mask at the photo's resolution with food over `food` (photo pixels), background elsewhere.
    static func mask(food: (x: Range<Int>, y: Range<Int>)?, scale: Int = 1) -> FoodMask {
        let size = PixelSize(width: lens.size.width / scale, height: lens.size.height / scale)
        var classes = [UInt8](repeating: background, count: size.count)
        if let food {
            for y in 0..<size.height where food.y.contains(y * scale) {
                for x in 0..<size.width where food.x.contains(x * scale) {
                    classes[y * size.width + x] = rice
                }
            }
        }
        return FoodMask(size: size, scale: Double(scale), classes: classes)
    }

    /// A depth map of `size` at `background` mm, with `value(x, y)` where it gives one.
    static func depth(_ size: PixelSize = lens.size, background: Float = 500, _ value: (Int, Int) -> Float? = { _, _ in nil }) -> DepthMap {
        var millimetres = [Float](repeating: background, count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                if let v = value(x, y) { millimetres[y * size.width + x] = v }
            }
        }
        return DepthMap(size: size, lens: lens.scaled(to: size), millimetres: millimetres, confidence: [UInt8](repeating: 2, count: size.count))
    }

    // MARK: Distance

    @Test func theDistanceIsTheMedianDepthOverTheFoodPixels() {
        // Food over 10 × 10 pixels; its depths rise from 300 to 399 along the rows, with one pixel
        // that has no distance. The background is far nearer, so it must not count.
        let food = (x: 20..<30, y: 10..<20)
        let depth = Self.depth(background: 100) { x, y in
            guard food.x.contains(x), food.y.contains(y) else { return nil }
            return (x, y) == (20, 10) ? .nan : Float(300 + (y - 10) * 10 + (x - 20))
        }
        // 99 readings, 301 to 399: the median is the 50th.
        let distance = FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: depth, planeHeight: 0)
        #expect(distance == 350)
    }

    @Test func aMaskAndADepthMapOfOtherSizesAreReadAtTheSamePlaces() {
        let food = (x: 60..<80, y: 40..<60)
        // The depth map at a quarter of the photo's size, food pixels at 320 mm.
        let quarter = PixelSize(width: 25, height: 20)
        let depth = Self.depth(quarter) { x, y in food.x.contains(x * 4) && food.y.contains(y * 4) ? 320 : nil }
        let distance = FoodDistance.measure(food: Self.mask(food: food, scale: 2), lens: Self.lens, pose: Self.pose, depth: depth, planeHeight: nil)
        #expect(distance == 320)
    }

    @Test func withoutDepthItIsTheDistanceToWhereTheRayThroughTheFoodsCentreMeetsTheHorizontalPlane() throws {
        // Food centred at photo (80, 40): the ray leaves the lens 0.3 to the side for each unit forward.
        let food = (x: 75..<85, y: 35..<45)
        let distance = try #require(FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: nil, planeHeight: 0))
        #expect(abs(distance - 350 * (1.09).squareRoot()) < 1e-9)

        // A plane 50 mm higher is 50 mm nearer along the axis.
        let higher = try #require(FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: nil, planeHeight: 50))
        #expect(abs(higher - 300 * (1.09).squareRoot()) < 1e-9)
    }

    @Test func foodWithNoDepthReadingIsMeasuredOnThePlane() {
        let food = (x: 45..<55, y: 35..<45)
        let depth = Self.depth { x, y in food.x.contains(x) && food.y.contains(y) ? .nan : nil }
        let distance = FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: depth, planeHeight: 0)
        #expect(distance == 350)
    }

    @Test func withNoFoodInViewTheSameMeasurementIsTakenAtTheFramesCentre() {
        let depth = Self.depth { x, y in (x, y) == (50, 40) ? 410 : nil }
        for mask in [nil, Self.mask(food: nil)] {
            #expect(FoodDistance.measure(food: mask, lens: Self.lens, pose: Self.pose, depth: depth, planeHeight: 0) == 410)
            #expect(FoodDistance.measure(food: mask, lens: Self.lens, pose: Self.pose, depth: nil, planeHeight: 0) == 350)
            #expect(FoodDistance.measure(food: mask, lens: Self.lens, pose: Self.pose, depth: Self.depth { _, _ in .nan }, planeHeight: 0) == 350)
        }
    }

    @Test func withNeitherDepthNorAPlaneInFrontThereIsNoDistance() {
        let food = (x: 45..<55, y: 35..<45)
        #expect(FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: nil, planeHeight: nil) == nil)
        // A plane above the camera is behind the ray.
        #expect(FoodDistance.measure(food: Self.mask(food: food), lens: Self.lens, pose: Self.pose, depth: nil, planeHeight: 400) == nil)
    }

    @Test func theRaycastGoesThroughTheFoodsCentreOrTheFramesCentre() {
        let food = (x: 75..<85, y: 35..<45)
        #expect(FoodDistance.centre(food: Self.mask(food: food), photo: Self.lens.size) == PixelPoint(x: 80, y: 40))
        #expect(FoodDistance.centre(food: Self.mask(food: nil), photo: Self.lens.size) == PixelPoint(x: 50, y: 40))
        #expect(FoodDistance.centre(food: nil, photo: Self.lens.size) == PixelPoint(x: 50, y: 40))
    }

    // MARK: The live segmenter

    @Test func aRunGivesTheMaskOfEachPixelsHighestClassWhereThereIsFoodArea() throws {
        let size = PixelSize(width: 4, height: 2)
        let classes = [Self.background, Self.rice, Self.rice, Self.background, UInt8(FoodList.unknownFood), Self.background, Self.background, Self.background]
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for (pixel, classIndex) in classes.enumerated() {
            values[Int(classIndex) * size.count + pixel] = 5
        }
        let scores = ClassScores(size: size, classCount: FoodList.classCount, scale: 3, values: values)
        let mask = try #require(LiveSegmentation.food(in: scores))
        #expect(mask.classes == classes)
        #expect(mask.scale == 3)

        let none = ClassScores(
            size: size, classCount: FoodList.classCount, scale: 3,
            values: (0..<FoodList.classCount * size.count).map { $0 / size.count == FoodList.background ? 5 : 0 }
        )
        #expect(LiveSegmentation.food(in: none) == nil)
    }

    // MARK: Rates

    @Test func theLiveSegmenterStartsOnlyWhenTheLastRunHasFinishedAndAtMostFourTimesASecond() {
        var runs = LiveRuns()
        var starts: [Bool] = []
        starts.append(runs.start(at: 0))
        // The first run has not finished.
        starts.append(runs.start(at: 0.5))
        runs.finish()
        starts.append(runs.start(at: 0.5))
        runs.finish()
        // A quarter of a second has not passed since the last start.
        starts.append(runs.start(at: 0.74))
        starts.append(runs.start(at: 0.75))
        #expect(starts == [true, false, true, false, true])
    }

    @Test func atSixtyFramesASecondTheLiveSegmenterRunsAtMostFourTimesASecond() {
        var runs = LiveRuns()
        var starts: [Double] = []
        var finishesAt: Double?
        for frame in 0..<600 {
            let time = Double(frame) / 60
            if let end = finishesAt, time >= end {
                runs.finish()
                finishesAt = nil
            }
            if runs.start(at: time) {
                starts.append(time)
                finishesAt = time + 0.05
            }
        }
        #expect(starts.count <= 40)
        #expect(starts.count >= 35)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $1 - $0 >= LiveRate.segmentation })
    }

    @Test func tiltAndDistanceArePublishedAtMostTenTimesASecond() {
        var throttle = Throttle(interval: LiveRate.telemetry)
        let published = (0..<600).map { Double($0) / 60 }.filter { throttle.allows(at: $0) }
        #expect(published.count <= 100)
        #expect(published.count >= 80)
        #expect(zip(published, published.dropFirst()).allSatisfy { $1 - $0 >= LiveRate.telemetry })
    }
}
