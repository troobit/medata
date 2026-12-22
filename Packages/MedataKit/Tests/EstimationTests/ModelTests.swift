import Foundation
import Testing
@testable import Estimation

/// Decoding a photo once and its preparation for the segmenter (estimation design, Determinism and
/// Segmenter; 3.1, 4.9).
struct PhotoTests {
    @Test(arguments: ["public.heic", "public.png"])
    func theSameDataDecodesToTheSamePixelsOnEveryCall(type: String) throws {
        let data = Photos.encoded(width: 64, height: 48, type: type) { x, y in
            (UInt8(x * 4), UInt8(y * 5), UInt8((x * y) % 256))
        }
        let first = try PhotoDecoder.decode(data)
        #expect(first.size == PixelSize(width: 64, height: 48))
        #expect(first.rgb.count == 64 * 48 * 3)
        for _ in 0..<5 {
            #expect(try PhotoDecoder.decode(data) == first)
        }
    }

    @Test func aLosslessPhotoDecodesToItsOwnPixels() throws {
        let data = Photos.encoded(width: 3, height: 2) { x, y in (UInt8(10 * x), UInt8(100 + y), 7) }
        let photo = try PhotoDecoder.decode(data)
        #expect(photo.rgb == [0, 100, 7, 10, 100, 7, 20, 100, 7, 0, 101, 7, 10, 101, 7, 20, 101, 7])
    }

    @Test func dataThatIsNoPhotoFailsToDecode() {
        #expect(throws: PhotoDecoderError.unreadable) { try PhotoDecoder.decode(Data([1, 2, 3])) }
    }

    @Test func paddingIsTheValueBlackTakesAfterNormalisation() {
        let expected = zip(Letterbox.mean, Letterbox.deviation).map { Float16(-$0 / $1) }
        #expect(Letterbox.padding == expected)
    }

    @Test func aWidePhotoFitsTheSideAndSitsAtTheTopLeft() {
        // Left half red, right half blue; halved, each half is two columns.
        let photo = DecodedPhoto(
            size: PixelSize(width: 8, height: 4),
            rgb: Array((0..<32).map { $0 % 8 < 4 ? [UInt8(255), 0, 0] : [0, 0, 255] }.joined())
        )
        let image = Letterbox.make(photo, side: 4)
        #expect(image.side == 4)
        #expect(image.content == PixelSize(width: 4, height: 2))
        #expect(image.scale == 2)
        let red = Self.normalised((255, 0, 0)), blue = Self.normalised((0, 0, 255))
        for y in 0..<4 {
            for x in 0..<4 {
                let expected = y >= 2 ? Letterbox.padding : x < 2 ? red : blue
                #expect(Self.pixel(image, x, y) == expected, "(\(x), \(y))")
            }
        }
    }

    @Test func aTallPhotoKeepsItsAspectAndPadsOnTheRight() {
        let image = Letterbox.make(Photos.uniform(width: 30, height: 60, (255, 128, 0)), side: 20)
        #expect(image.content == PixelSize(width: 10, height: 20))
        #expect(image.scale == 3)
        #expect(Self.pixel(image, 9, 19) == Self.normalised((255, 128, 0)))
        #expect(Self.pixel(image, 10, 0) == Letterbox.padding)
        #expect(Self.pixel(image, 19, 19) == Letterbox.padding)
        #expect(image.values.count == 3 * 20 * 20)
    }

    /// One square pixel's three channels.
    static func pixel(_ image: LetterboxedImage, _ x: Int, _ y: Int) -> [Float16] {
        (0..<3).map { image.values[($0 * image.side + y) * image.side + x] }
    }

    static func normalised(_ colour: (UInt8, UInt8, UInt8)) -> [Float16] {
        [colour.0, colour.1, colour.2].enumerated().map { channel, value in
            Float16((Double(value) / 255 - Letterbox.mean[channel]) / Letterbox.deviation[channel])
        }
    }
}

/// The stub models the Debug stub build and the package tests run (estimation design, Model
/// sources; 7.6, 15.1).
struct StubModelTests {
    static let lens = LensParameters(fx: 1440, fy: 1440, cx: 960, cy: 720, size: PixelSize(width: 1920, height: 1440))

    @Test func theSegmenterStubGivesWhiteRiceOverACentralDiscAndBackgroundElsewhere() async throws {
        let segmenter = StubSegmenter(inputSide: 200)
        let image = Letterbox.make(Photos.uniform(width: 400, height: 300, (90, 90, 90)), side: segmenter.inputSide)
        let scores = try await segmenter.scores(for: image)
        #expect(scores.classCount == 36)
        #expect(scores.size == PixelSize(width: 200, height: 150))
        #expect(scores.scale == image.scale)
        #expect(scores.values.count == 36 * 200 * 150)
        let rice = FoodList.keys.firstIndex(of: "white_rice")
        // The disc's radius is 20 % of the width, 40 score pixels, about the centre (100, 75).
        #expect(Self.top(scores, 100, 75) == rice)
        #expect(Self.top(scores, 100 + 38, 75) == rice)
        #expect(Self.top(scores, 100 + 41, 75) == FoodList.background)
        #expect(Self.top(scores, 100, 75 - 41) == FoodList.background)
        #expect(Self.top(scores, 0, 0) == FoodList.background)
        #expect(segmenter.identity.source == .stub)
        #expect(segmenter.foodListVersion == FoodList.version)
    }

    @Test func theReconstructionStubIsAFlatSurfaceWithADomeOverTheDisc() async throws {
        let model = StubReconstruction()
        let reconstruction = try await model.reconstruct(photo: Data(), lens: Self.lens)
        let depth = reconstruction.depth
        #expect(depth.size == Self.lens.size)
        #expect(depth.lens == Self.lens)
        #expect(reconstruction.reliability == 1)
        #expect(model.scaleThreshold == 0)
        #expect(model.identity.source == .stub)
        let at = { (x: Int, y: Int) in depth.millimetres[y * depth.size.width + x] }
        #expect(at(0, 0) == 350)
        #expect(at(1919, 1439) == 350)
        // 30 mm high at the centre; the disc's edge, 384 pixels out, meets the surface.
        #expect(abs(at(960, 720) - 320) < 0.01)
        #expect(at(960 + 390, 720) == 350)
        #expect(at(960 + 380, 720) < 350)
        // A spherical cap: half way out it is three quarters of its height or more.
        #expect(at(960 + 192, 720) < 350 - 22)
    }

    @Test func theCompletionStubIsTheSensorsDepthResampledToThePhotosSize() async throws {
        let size = PixelSize(width: 4, height: 3)
        let millimetres: [Float] = (0..<12).map { $0 == 5 ? .nan : 300 + Float($0) }
        let depth = DepthMap(size: size, lens: Self.lens.scaled(to: size), millimetres: millimetres, confidence: Array(repeating: 2, count: 12))
        let photoLens = Self.lens.scaled(to: PixelSize(width: 8, height: 6))
        let model = StubDepthCompletion()
        let completed = try await model.complete(photo: Data(), lens: photoLens, depth: depth)
        #expect(completed.size == photoLens.size)
        #expect(completed.lens == photoLens)
        for y in 0..<6 {
            for x in 0..<8 {
                let expected = millimetres[(y / 2) * 4 + x / 2]
                let value = completed.millimetres[y * 8 + x]
                #expect(value == expected || (value.isNaN && expected.isNaN), "(\(x), \(y))")
            }
        }
        #expect(model.identity.source == .stub)
    }

    @Test func theStubProviderGivesEveryModelAsAStubAndMayHoldNoReconstruction() throws {
        let provider: any ModelProvider = StubModels()
        let reconstruction = try #require(provider.reconstruction)
        #expect(provider.segmenter.identity.source == .stub)
        #expect(provider.depthCompletion.identity.source == .stub)
        #expect(reconstruction.identity.source == .stub)
        #expect(StubModels(withReconstruction: false).reconstruction == nil)
    }

    @Test func aModelIdentityRoundTripsThroughCodable() throws {
        let identity = ModelIdentity(source: .host, version: "0123456789ab")
        #expect(try JSONDecoder().decode(ModelIdentity.self, from: JSONEncoder().encode(identity)) == identity)
        #expect(String(decoding: try JSONEncoder().encode(ModelSource.bundled), as: UTF8.self) == #""bundled""#)
    }

    /// The highest-scoring class at a score pixel, ties to the lower index.
    static func top(_ scores: ClassScores, _ x: Int, _ y: Int) -> Int {
        (0..<scores.classCount).max { a, b in
            let (sa, sb) = (scores.score(a, x: x, y: y), scores.score(b, x: x, y: y))
            return sa < sb || (sa == sb && a > b)
        }!
    }
}
