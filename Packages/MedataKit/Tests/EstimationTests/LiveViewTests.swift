import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Estimation

/// The live view's measurements and rates (estimation design, Capture surface; 1.3 to 1.5, 14.1).
struct LiveViewTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let size = PixelSize(width: 40, height: 30)
    private var lens: LensParameters { LensParameters(fx: 40, fy: 40, cx: 20, cy: 15, size: size) }
    /// Straight down from 400 mm above the world's origin.
    private let down = CameraPose(worldFromCamera: RigidTransform(
        xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, 400, 0)
    ))

    /// Food over the cells where `isFood` holds, on a 10 × 10 grid.
    private func food(_ isFood: (Int, Int) -> Bool) -> LiveFood {
        let grid = PixelSize(width: 10, height: 10)
        return LiveFood(size: grid, isFood: (0..<100).map { isFood($0 % 10, $0 / 10) }, at: now)
    }

    /// A depth map 400 mm away, and 300 mm over its left half.
    private func depth(_ change: (inout [Float]) -> Void = { _ in }) -> DepthMap {
        var distances = (0..<size.count).map { $0 % size.width < size.width / 2 ? Float(300) : 400 }
        change(&distances)
        return DepthMap(size: size, lens: lens, millimetres: distances, confidence: [UInt8](repeating: 2, count: size.count))
    }

    // MARK: live food

    @Test func liveFoodReadsEveryFourthScoreAndCountsListFoodsAndUnknownFood() {
        let scoreSize = PixelSize(width: 9, height: 5)
        var scores = [Float16](repeating: 0, count: FoodList.classCount * scoreSize.count)
        func set(_ index: Int, x: Int, y: Int) {
            scores[index * scoreSize.count + y * scoreSize.width + x] = 5
        }
        for y in 0..<scoreSize.height {
            for x in 0..<scoreSize.width { set(FoodList.background, x: x, y: y) }
        }
        scores[FoodList.background * scoreSize.count] = 0
        set(3, x: 0, y: 0)
        scores[FoodList.background * scoreSize.count + 4] = 0
        set(FoodList.unknownFood, x: 4, y: 0)
        scores[FoodList.background * scoreSize.count + 8] = 0
        set(FoodList.unsupportedLiquid, x: 8, y: 0)
        // Food at a score the grid does not read.
        set(3, x: 1, y: 1)

        let live = LiveFood(scores: ClassScores(classes: FoodList.classCount, size: scoreSize, photo: scoreSize, scores: scores), at: now)
        #expect(live.size == PixelSize(width: 3, height: 2))
        #expect(live.isFood == [true, true, false, false, false, false])
        #expect(live.hasFood)
        #expect(live.at == now)
    }

    // MARK: distance

    @Test func withDepthTheDistanceIsTheMedianDepthOverTheFoodPixels() {
        // Food on the left half, where the map reads 300, with a few pixels far off.
        let left = food { x, _ in x < 5 }
        let map = depth { distances in
            for index in 0..<5 { distances[index] = 5000 }
            distances[40] = .nan
        }
        #expect(FoodDistance.measure(food: left, depth: map, lens: lens, pose: down, planeHeight: nil) == 300)
        // Food on the right half reads the right half, not the frame's centre or the whole frame.
        let right = food { x, _ in x >= 8 }
        #expect(FoodDistance.measure(food: right, depth: map, lens: lens, pose: down, planeHeight: 0) == 400)
    }

    @Test func withoutDepthItIsTheDistanceToWhereTheRayThroughTheFoodsCentreMeetsTheHorizontalPlane() throws {
        // Food centred on the frame: straight down to the plane.
        let centred = food { x, y in (4...5).contains(x) && (4...5).contains(y) }
        let straight = try #require(FoodDistance.measure(food: centred, depth: nil, lens: lens, pose: down, planeHeight: 0))
        #expect(abs(straight - 400) < 1e-9)
        // A plane 100 mm above the origin is nearer.
        let raised = try #require(FoodDistance.measure(food: centred, depth: nil, lens: lens, pose: down, planeHeight: 100))
        #expect(abs(raised - 300) < 1e-9)

        // Food off the centre: its centre is at pixel (36, 15), 16 pixels right of the lens's axis.
        let off = food { x, _ in x >= 8 }
        let slant = try #require(FoodDistance.measure(food: off, depth: nil, lens: lens, pose: down, planeHeight: 0))
        #expect(abs(slant - 400 * (1 + 0.4 * 0.4).squareRoot()) < 1e-9)
    }

    @Test func withNoFoodInViewTheSameMeasurementIsTakenAtTheFramesCentre() throws {
        let none = food { _, _ in false }
        // With depth: the map's centre pixel, which is on the right half.
        #expect(FoodDistance.measure(food: none, depth: depth(), lens: lens, pose: down, planeHeight: nil) == 400)
        #expect(FoodDistance.measure(food: nil, depth: depth(), lens: lens, pose: down, planeHeight: nil) == 400)
        // Without: the ray through the frame's centre.
        // The same height, turned 25° from straight down.
        var turned = RigidTransform.rotation(about: Vector3(1, 0, 0), degrees: 25) * down.worldFromCamera
        turned.translation = down.worldFromCamera.translation
        let tilted = CameraPose(worldFromCamera: turned)
        let distance = try #require(FoodDistance.measure(food: nil, depth: nil, lens: lens, pose: tilted, planeHeight: 0))
        #expect(abs(distance - 400 / cos(25 * Double.pi / 180)) < 1e-6)
    }

    @Test func whereNeitherCanBeMeasuredThereIsNoDistance() {
        #expect(FoodDistance.measure(food: nil, depth: nil, lens: lens, pose: down, planeHeight: nil) == nil)
        // A plane above the camera is not met.
        #expect(FoodDistance.measure(food: nil, depth: nil, lens: lens, pose: down, planeHeight: 500) == nil)
        // Depth with no distance at the food falls back to the plane.
        let empty = depth { distances in distances = distances.map { _ in .nan } }
        let centred = food { x, y in (4...5).contains(x) && (4...5).contains(y) }
        #expect(FoodDistance.measure(food: centred, depth: empty, lens: lens, pose: down, planeHeight: nil) == nil)
        #expect(FoodDistance.measure(food: centred, depth: empty, lens: lens, pose: down, planeHeight: 0).map { abs($0 - 400) < 1e-9 } == true)
    }

    // MARK: rates

    @Test func aLiveRunStartsOnlyWhenTheLastHasFinishedAndAtMostFourTimesASecond() {
        var runs = LiveRuns()
        let first = runs.start(at: now)
        // The last run is still in flight, however long ago it started.
        let whileInFlight = runs.start(at: now + 1)
        runs.finish()
        let afterFinish = runs.start(at: now + 1)
        runs.finish()
        // Finished, but less than a quarter of a second since the last start.
        let tooSoon = runs.start(at: now + 1.249)
        let onTheQuarter = runs.start(at: now + 1.25)
        #expect([first, whileInFlight, afterFinish, tooSoon, onTheQuarter] == [true, false, true, false, true])

        // Frames at 30 a second with runs that finish at once: four starts in a second.
        var steady = LiveRuns()
        var starts = 0
        for frame in 0..<30 where steady.start(at: now + Double(frame) / 30) {
            starts += 1
            steady.finish()
        }
        #expect(starts == 4)
    }

    @Test func tiltAndDistanceArePublishedAtMostTenTimesASecond() {
        var throttle = Throttle(interval: Telemetry.interval)
        let published = (0..<60).filter { throttle.pass(at: now + Double($0) / 60) }
        #expect(published.count == 10)
        #expect(published.first == 0)
    }

    // MARK: the photo

    @Test func aPhotoIsEncodedAsHEICAndDecodesToItsOwnSize() throws {
        let (width, height) = (64, 48)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            pixels[index * 4] = UInt8(index % 256)
            pixels[index * 4 + 1] = 90
            pixels[index * 4 + 3] = 255
        }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let data = try PhotoEncoder.heic(image)
        // An ISO base media file of the HEIC brand, with no Exif or location block.
        #expect(String(data: data[4..<12], encoding: .ascii) == "ftypheic")
        #expect(data.range(of: Data("Exif".utf8)) == nil)
        #expect(Orientation(ofPhoto: data) == .up)
        // A photo taken with the phone upright keeps how it is turned, and nothing of the device or the place.
        let turned = try PhotoEncoder.heic(image, orientation: .right)
        #expect(Orientation(ofPhoto: turned) == .right)
        let properties = try #require(
            CGImageSourceCreateWithData(turned as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        )
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
        #expect(properties[kCGImagePropertyMakerAppleDictionary] == nil)
        #expect(try PhotoDecoder.decode(turned).size == PhotoDecoder.decode(data).size)
        #expect(try PhotoDecoder.decode(data).size == PixelSize(width: width, height: height))
        // The frame in memory decodes to the bytes it was made from.
        let decoded = try PhotoDecoder.decode(image)
        #expect(decoded.rgb[3] == 1 && decoded.rgb[4] == 90 && decoded.rgb[5] == 0)
    }
}
