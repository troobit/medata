import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Estimation

/// `PhotoDecoder`, `Letterbox`, the stub models and `StubModels` (estimation design: Segmenter, Model sources).
struct ModelTests {
    // MARK: PhotoDecoder

    @Test func aPhotoDecodesToTheSamePixelsOnEveryCall() throws {
        let pixels = TestPhoto.gradient(width: 16, height: 12)
        for type in ["public.png", "public.heic"] {
            let data = try TestPhoto.encode(pixels, width: 16, height: 12, type: type)
            let first = try PhotoDecoder.decode(data)
            #expect(first.size == PixelSize(width: 16, height: 12))
            #expect(first.rgb.count == 16 * 12 * 3)
            for _ in 0..<3 {
                #expect(try PhotoDecoder.decode(data) == first)
            }
        }
    }

    @Test func aLosslessPhotoDecodesToThePixelsItWasMadeFrom() throws {
        let pixels = TestPhoto.gradient(width: 16, height: 12)
        let decoded = try PhotoDecoder.decode(TestPhoto.encode(pixels, width: 16, height: 12, type: "public.png"))
        #expect(decoded.rgb == pixels)
    }

    @Test func dataThatIsNoImageThrows() {
        #expect(throws: PhotoDecoder.Failure.self) { try PhotoDecoder.decode(Data([1, 2, 3])) }
    }

    // MARK: Letterbox

    @Test func thePhotoIsScaledToFitTheSideWithItsAspectKeptAndPlacedAtTheTopLeft() {
        // A photo twice as wide as it is high, one colour.
        let photo = DecodedPhoto(size: PixelSize(width: 8, height: 4), rgb: Array([255, 0, 128].cycled(times: 32)))
        let image = Letterbox.make(photo, side: 4)
        #expect(image.side == 4)
        #expect(image.content == PixelSize(width: 4, height: 2))
        #expect(image.photo == photo.size)
        #expect(image.values.count == 3 * 4 * 4)

        let colour: [Float] = [1, 0, 128.0 / 255]
        for channel in 0..<3 {
            let expected = (colour[channel] - Letterbox.mean[channel]) / Letterbox.deviation[channel]
            for y in 0..<2 {
                for x in 0..<4 {
                    #expect(abs(image.value(channel: channel, x: x, y: y) - expected) < 1e-6)
                }
            }
        }
    }

    @Test func paddingIsTheValueBlackTakesAfterNormalisation() {
        let photo = DecodedPhoto(size: PixelSize(width: 8, height: 4), rgb: [UInt8](repeating: 200, count: 96))
        let image = Letterbox.make(photo, side: 4)
        let black: [Float] = [(0 - 0.485) / 0.229, (0 - 0.456) / 0.224, (0 - 0.406) / 0.225]
        for channel in 0..<3 {
            for y in 2..<4 {
                for x in 0..<4 {
                    #expect(image.value(channel: channel, x: x, y: y) == black[channel])
                }
            }
        }
    }

    @Test func scalingIsBilinear() {
        // Four columns of grey 0, 100, 200, 60 halve to the means of each pair.
        let row: [UInt8] = [0, 100, 200, 60].flatMap { [$0, $0, $0] }
        let photo = DecodedPhoto(size: PixelSize(width: 4, height: 2), rgb: row + row)
        let image = Letterbox.make(photo, side: 2)
        #expect(image.content == PixelSize(width: 2, height: 1))
        let expected: [Float] = [50, 130].map { ($0 / 255 - Letterbox.mean[0]) / Letterbox.deviation[0] }
        #expect(abs(image.value(channel: 0, x: 0, y: 0) - expected[0]) < 1e-6)
        #expect(abs(image.value(channel: 0, x: 1, y: 0) - expected[1]) < 1e-6)
    }

    @Test func aTallPhotoFitsByItsHeight() {
        let photo = DecodedPhoto(size: PixelSize(width: 30, height: 40), rgb: [UInt8](repeating: 9, count: 3600))
        #expect(Letterbox.make(photo, side: 8).content == PixelSize(width: 6, height: 8))
    }

    // MARK: Stub models

    @Test func theSegmenterStubGivesWhiteRiceOverADiscAtTheCentreAndBackgroundElsewhere() async throws {
        let segmenter = StubSegmenter(inputSide: 40)
        let photo = DecodedPhoto(size: PixelSize(width: 80, height: 60), rgb: [UInt8](repeating: 0, count: 14_400))
        let scores = try await segmenter.scores(for: Letterbox.make(photo, side: segmenter.inputSide))
        #expect(scores.classes == FoodList.classCount)
        #expect(scores.size == PixelSize(width: 40, height: 30))
        #expect(scores.photo == photo.size)

        let rice = try #require(FoodList.index(of: "white_rice"))
        // The disc's radius is 20 % of the width: 8 pixels about (20, 15).
        #expect(scores.highestClass(x: 20, y: 15) == rice)
        #expect(scores.highestClass(x: 13, y: 15) == rice)
        #expect(scores.highestClass(x: 27, y: 14) == rice)
        #expect(scores.highestClass(x: 20, y: 22) == rice)
        #expect(scores.highestClass(x: 11, y: 15) == FoodList.background)
        #expect(scores.highestClass(x: 20, y: 5) == FoodList.background)
        #expect(scores.highestClass(x: 0, y: 0) == FoodList.background)
        #expect(scores.highestClass(x: 39, y: 29) == FoodList.background)

        #expect(segmenter.identity.source == .stub)
        #expect(segmenter.foodListVersion == FoodList.version)
    }

    @Test func theReconstructionStubGivesAFlatSurface350AwayWithADome30HighOverTheDisc() async throws {
        let stub = StubReconstruction()
        let lens = LensParameters(fx: 60, fy: 60, cx: 40.5, cy: 30.5, size: PixelSize(width: 81, height: 61))
        let reconstruction = try await stub.reconstruct(photo: Data(), lens: lens)
        let depth = reconstruction.depth
        #expect(depth.size == lens.size)
        #expect(depth.lens == lens)
        let values = depth.distances
        func at(_ x: Int, _ y: Int) -> Float { values[y * 81 + x] }
        #expect(at(0, 0) == 350)
        #expect(at(80, 60) == 350)
        #expect(at(40, 10) == 350)
        // The dome's top is at the photo's centre, and it meets the surface at 20 % of the width.
        #expect(abs(at(40, 30) - 320) < 1e-3)
        #expect(at(30, 30) > 320 && at(30, 30) < 350)
        #expect(at(40, 30) < at(35, 30) && at(35, 30) < at(27, 30))
        #expect(at(23, 30) == 350)
        #expect(values.allSatisfy { $0 >= 320 - 1e-3 && $0 <= 350 })

        #expect(reconstruction.reliability == 1)
        #expect(stub.scaleThreshold == 0)
        #expect(stub.identity.source == .stub)
    }

    @Test func theCompletionStubGivesTheSensorsDepthResampledToThePhotosSize() async throws {
        let stub = StubDepthCompletion()
        let lens = LensParameters(fx: 60, fy: 60, cx: 4, cy: 2, size: PixelSize(width: 8, height: 4))
        let depthSize = PixelSize(width: 4, height: 2)
        // Distance rises by 10 mm a depth pixel along x.
        let sensor = DepthMap(
            size: depthSize, lens: lens.scaled(to: depthSize),
            millimetres: [300, 310, 320, 330, 300, 310, 320, 330], confidence: [2, 2, 0, 1, 2, 2, 2, 2]
        )
        let image = try await stub.complete(photo: Data(), lens: lens, depth: sensor)
        #expect(image.size == lens.size)
        #expect(image.lens == lens)
        let values = image.distances
        // A photo pixel between two depth pixels takes their weighted mean, whatever the confidence; the edges repeat.
        #expect(values[0..<8].elementsEqual([300, 302.5, 307.5, 312.5, 317.5, 322.5, 327.5, 330]) { abs($0 - $1) < 1e-3 })
        #expect(values[8..<16].elementsEqual(values[0..<8]))
        #expect(stub.identity.source == .stub)
    }

    @Test func theCompletionStubKeepsAPixelWithNoDistanceEmpty() async throws {
        let stub = StubDepthCompletion()
        let lens = LensParameters(fx: 60, fy: 60, cx: 2, cy: 1, size: PixelSize(width: 4, height: 2))
        let sensor = DepthMap(size: lens.size, lens: lens, millimetres: [300, .nan, 320, 330, 300, 310, 320, 330], confidence: [UInt8](repeating: 2, count: 8))
        let values = try await stub.complete(photo: Data(), lens: lens, depth: sensor).distances
        #expect(values[1].isNaN)
        #expect(values[0] == 300 && values[5] == 310)
    }

    // MARK: Provider

    @Test func everyStubsSourceIsStubAndAProviderMayLackEitherShapeModel() throws {
        let models = StubModels()
        #expect(try models.segmenter().identity.source == .stub)
        #expect(try #require(models.depthCompletion()).identity.source == .stub)
        #expect(try #require(models.reconstruction()).identity.source == .stub)

        let without: any ModelProvider = StubModels(hasReconstruction: false, hasDepthCompletion: false)
        #expect(try without.reconstruction() == nil)
        #expect(try without.depthCompletion() == nil)
        #expect(try without.segmenter().identity == ModelIdentity(source: .stub, version: "stub"))
    }

    @Test func classScoresKeepSixteenBitFloatsAndRoundTripThroughCodable() throws {
        let values: [Float16] = [0.5, -1.25, 3, .infinity, 0, 7, 8, 9]
        let scores = ClassScores(classes: 2, size: PixelSize(width: 2, height: 2), photo: PixelSize(width: 4, height: 4), scores: values)
        #expect(scores.scores == values)
        #expect(scores.values.count == 16)
        #expect(scores.score(class: 1, x: 1, y: 0) == 7)
        #expect(scores.highestClass(x: 0, y: 0) == 0)
        #expect(scores.highestClass(x: 0, y: 1) == 1)
        let decoded = try JSONDecoder().decode(ClassScores.self, from: JSONEncoder().encode(scores))
        #expect(decoded == scores)
    }
}

/// Photos for tests, made and encoded with ImageIO.
enum TestPhoto {
    /// RGB bytes, row-major, every pixel different from its neighbours.
    static func gradient(width: Int, height: Int) -> [UInt8] {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                pixels += [UInt8(x * 255 / max(1, width - 1)), UInt8(y * 255 / max(1, height - 1)), UInt8((x * 7 + y * 13) % 256)]
            }
        }
        return pixels
    }

    static func encode(_ rgb: [UInt8], width: Int, height: Int, type: String) throws -> Data {
        var rgbx: [UInt8] = []
        for index in 0..<(width * height) {
            rgbx += [rgb[index * 3], rgb[index * 3 + 1], rgb[index * 3 + 2], 255]
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(rgbx) as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

extension Array {
    func cycled(times: Int) -> [Element] {
        (0..<times).flatMap { _ in self }
    }
}
