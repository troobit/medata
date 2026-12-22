import Foundation

// The stub models (platform 4.2; estimation design, Model sources). They are always compiled, so the
// package tests use them; under MODEL_STUB the app's provider gives a stub for every model. Their
// shapes are starting values (Q47).

/// Every model as a stub, with or without a reconstruction model.
public struct StubModels: ModelProvider {
    public let segmenter: any SegmenterModel = StubSegmenter()
    public let depthCompletion: any DepthCompletionModel = StubDepthCompletion()
    public let reconstruction: (any ReconstructionModel)?

    public init(withReconstruction: Bool = true) {
        reconstruction = withReconstruction ? StubReconstruction() : nil
    }

    static let identity = ModelIdentity(source: .stub, version: "stub-1")

    /// The disc the stubs place food on: at the image's centre, with a radius of 20 % of its width.
    static func distanceFromDisc(x: Int, y: Int, size: PixelSize) -> (distance: Double, radius: Double) {
        let dx = Double(x) + 0.5 - Double(size.width) / 2
        let dy = Double(y) + 0.5 - Double(size.height) / 2
        return ((dx * dx + dy * dy).squareRoot(), 0.2 * Double(size.width))
    }
}

/// White rice over the disc and background elsewhere.
public struct StubSegmenter: SegmenterModel {
    public let identity = StubModels.identity
    public let foodListVersion = FoodList.version
    public let inputSide: Int

    public init(inputSide: Int = 641) {
        self.inputSide = inputSide
    }

    /// The score of the class a pixel is given; every other class scores 0.
    static let assigned: Float16 = 10

    public func scores(for input: LetterboxedImage) async throws -> ClassScores {
        let size = input.content
        let rice = FoodList.keys.firstIndex(of: "white_rice")!
        var values = [Float16](repeating: 0, count: FoodList.classCount * size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let (distance, radius) = StubModels.distanceFromDisc(x: x, y: y, size: size)
                let assigned = distance <= radius ? rice : FoodList.background
                values[(assigned * size.height + y) * size.width + x] = Self.assigned
            }
        }
        return ClassScores(size: size, classCount: FoodList.classCount, scale: input.scale, values: values)
    }
}

/// A flat surface 350 mm away with a dome 30 mm high over the disc, reliability 1 and threshold 0,
/// so `own` may be chosen on any phone.
public struct StubReconstruction: ReconstructionModel {
    public let identity = StubModels.identity
    public let scaleThreshold = 0.0

    public init() {}

    static let surface = 350.0
    static let height = 30.0

    public func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        let size = lens.size
        // The dome is a spherical cap; pixel distances are taken to millimetres at the surface.
        let millimetresPerPixel = Self.surface / lens.fx
        let base = 0.2 * Double(size.width) * millimetresPerPixel
        let sphere = (base * base + Self.height * Self.height) / (2 * Self.height)
        var millimetres = [Float](repeating: Float(Self.surface), count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let (distance, radius) = StubModels.distanceFromDisc(x: x, y: y, size: size)
                guard distance <= radius else { continue }
                let out = distance * millimetresPerPixel
                let height = (sphere * sphere - out * out).squareRoot() - (sphere - Self.height)
                millimetres[y * size.width + x] = Float(Self.surface - height)
            }
        }
        return Reconstruction(depth: DepthImage(size: size, lens: lens, millimetres: millimetres), reliability: 1)
    }
}

/// The sensor's depth resampled to the photo's size, each photo pixel taking the nearest depth pixel.
public struct StubDepthCompletion: DepthCompletionModel {
    public let identity = StubModels.identity

    public init() {}

    public func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        let size = lens.size
        let nearest = { (index: Int, from: Int, to: Int) in min(to - 1, Int((Double(index) + 0.5) * Double(to) / Double(from))) }
        let columns = (0..<size.width).map { nearest($0, size.width, depth.size.width) }
        var millimetres = [Float](repeating: .nan, count: size.count)
        for y in 0..<size.height {
            let row = nearest(y, size.height, depth.size.height) * depth.size.width
            for x in 0..<size.width {
                millimetres[y * size.width + x] = depth.millimetres[row + columns[x]]
            }
        }
        return DepthImage(size: size, lens: lens, millimetres: millimetres)
    }
}
