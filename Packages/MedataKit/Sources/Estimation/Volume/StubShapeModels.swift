import Foundation

/// The reconstruction stub: a flat surface 350 mm away with a dome 30 mm high over the stub
/// segmenter's disc, and reliability 1 with threshold 0, so `own` may be chosen on any phone.
public struct StubReconstruction: ReconstructionModel {
    public let identity = ModelIdentity.stub
    public let scaleThreshold = 0.0

    static let surface = 350.0
    static let height = 30.0

    public init() {}

    public func reconstruct(photo: Data, lens: LensParameters) async throws -> Reconstruction {
        let size = lens.size
        let disc = StubDisc(in: size)
        var distances = [Float](repeating: Float(Self.surface), count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let reach = disc.reach(x: x, y: y)
                if reach < 1 {
                    distances[y * size.width + x] = Float(Self.surface - Self.height * (1 - reach * reach).squareRoot())
                }
            }
        }
        return Reconstruction(depth: DepthImage(size: size, lens: lens, millimetres: distances), reliability: 1)
    }
}

/// The completion stub: the sensor's depth resampled to the photo's size.
public struct StubDepthCompletion: DepthCompletionModel {
    public let identity = ModelIdentity.stub

    public init() {}

    public func complete(photo: Data, lens: LensParameters, depth: DepthMap) async throws -> DepthImage {
        let size = lens.size
        let source = depth.distances
        let width = depth.size.width
        // A neighbour with no weight is not read, so a pixel with no distance empties only the pixels that would read it.
        func mix(_ a: Float, _ b: Float, _ fraction: Float) -> Float {
            fraction == 0 ? a : a * (1 - fraction) + b * fraction
        }
        let columns = (0..<size.width).map { Sample(at: $0, of: size.width, in: depth.size.width) }
        var distances = [Float](repeating: .nan, count: size.count)
        for y in 0..<size.height {
            let row = Sample(at: y, of: size.height, in: depth.size.height)
            for x in 0..<size.width {
                let column = columns[x]
                let upper = mix(source[row.low * width + column.low], source[row.low * width + column.high], column.fraction)
                let lower = mix(source[row.high * width + column.low], source[row.high * width + column.high], column.fraction)
                distances[y * size.width + x] = mix(upper, lower, row.fraction)
            }
        }
        return DepthImage(size: size, lens: lens, millimetres: distances)
    }
}
