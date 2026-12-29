import Foundation
@testable import Estimation

/// Tiny models as Core ML files, for photos of `size`, written as the model format's protocol buffer.
enum TestModelFile {
    static let size = PixelSize(width: 160, height: 120)

    /// One layer that gives white rice where the photo is bright and background where it is dark.
    static func segmenter(version: String, foodList: String = FoodList.version, in folder: URL) throws -> URL {
        let side = size.width
        let metadata = [ModelMetadata.version: version, ModelMetadata.foodListVersion: foodList].reduce(Data()) { data, entry in
            data + message(100, message(1, Data(entry.key.utf8)) + message(2, Data(entry.value.utf8)))
        }
        let description = feature(1, "image", [1, 3, side, side]) + feature(10, "scores", [1, FoodList.classCount, side, side]) + message(100, metadata)
        // White rice is the sum of the three channels, background 0, and every other class is far below both.
        let weights = [Float](repeating: 1, count: 3) + [Float](repeating: 0, count: (FoodList.classCount - 1) * 3)
        let bias = (0..<FoodList.classCount).map { [0, FoodList.background].contains($0) ? Float(0) : -100 }
        let layer = convolution(to: "scores", weights: weights, bias: bias)
        let file = folder.appending(path: "\(version).mlmodel")
        // The network (500) maps its arrays exactly (5), so they keep four dimensions.
        try (varint(1, 4) + message(2, description) + message(500, layer + varint(5, 1))).write(to: file)
        return file
    }

    /// A reconstruction model that gives the dome of `StubReconstruction` for any photo, its distances at `scale` of the true ones.
    static func reconstruction(version: String, scale: Float, reliability: Float, in folder: URL) async throws -> URL {
        let dome = try await StubReconstruction().reconstruct(photo: Data(), lens: LensParameters(fx: 116, fy: 116, cx: 80, cy: 60, size: size)).depth
        let metadata = [ModelMetadata.version: version, ModelMetadata.scaleThreshold: "2"].reduce(Data()) { data, entry in
            data + message(100, message(1, Data(entry.key.utf8)) + message(2, Data(entry.value.utf8)))
        }
        let description = photo + feature(10, "depth", [1, 1, size.height, size.width]) + feature(10, "reliability", [1]) + message(100, metadata)
        // The photo times 0, as every input has to be used, and to that the distances as a bias (250). The reliability is a constant (1070).
        func values(_ values: [Float]) -> Data { message(2, message(1, floats(values))) }
        let distances = message(1, packed([1, size.height, size.width])) + values(dome.distances.map { $0 * scale / 1000 })
        let layers = convolution(to: "nothing", weights: [0, 0, 0], bias: [0])
            + message(1, message(1, Data("depth".utf8)) + message(2, Data("nothing".utf8)) + message(3, Data("depth".utf8)) + message(250, distances))
            + message(1, message(1, Data("reliability".utf8)) + message(3, Data("reliability".utf8)) + message(1070, message(1, packed([1])) + values([reliability])))
        let file = folder.appending(path: "\(version).mlmodel")
        // The network (500) maps its arrays exactly (5) and its image to four dimensions (6).
        try (varint(1, 4) + message(2, description) + message(500, layers + varint(5, 1) + varint(6, 1))).write(to: file)
        return file
    }

    /// A depth-completion model that gives the depth it is prompted with, in metres, `shift` further away.
    static func depthCompletion(version: String, depth: PixelSize, shift: Float = 0, in folder: URL) throws -> URL {
        let map = [1, 1, depth.height, depth.width]
        let metadata = message(100, message(1, Data(ModelMetadata.version.utf8)) + message(2, Data(version.utf8)))
        let description = photo + feature(1, "prompt", map) + feature(10, "depth", map) + message(100, metadata)
        // The photo is read by a layer whose output nothing takes. The depth is a linear activation (130, 5) with the shift as its beta (2).
        let linear = message(5, float(1, 1) + float(2, shift))
        let layers = convolution(to: "nothing", weights: [0, 0, 0], bias: [0])
            + message(1, message(1, Data("depth".utf8)) + message(2, Data("prompt".utf8)) + message(3, Data("depth".utf8)) + message(130, linear))
        let file = folder.appending(path: "\(version).mlmodel")
        try (varint(1, 4) + message(2, description) + message(500, layers + varint(5, 1) + varint(6, 1))).write(to: file)
        return file
    }

    /// The input `image` (1) of `size`, red, green and blue.
    private static var photo: Data {
        message(1, message(1, Data("image".utf8)) + message(3, message(4, varint(1, size.width) + varint(2, size.height) + varint(3, 20))))
    }

    /// An input (1) or output (10) that is an array of 32-bit floats.
    private static func feature(_ field: Int, _ name: String, _ shape: [Int]) -> Data {
        message(field, message(1, Data(name.utf8)) + message(3, message(5, message(1, packed(shape)) + varint(2, 65568))))
    }

    /// A model file as the package that Xcode and Core ML Tools write.
    static func package(_ model: URL, as package: URL) throws {
        let folder = package.appending(path: "Data/com.apple.CoreML")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: model, to: folder.appending(path: "model.mlmodel"))
        let id = UUID().uuidString
        try Data("""
            { "fileFormatVersion": "1.0.0", "rootModelIdentifier": "\(id)", "itemInfoEntries": { "\(id)": {
              "author": "com.apple.CoreML", "description": "CoreML Model Specification", "name": "model.mlmodel", "path": "com.apple.CoreML/model.mlmodel" } } }
            """.utf8).write(to: package.appending(path: "Manifest.json"))
    }

    /// A layer of the photo's three channels: a convolution (100) with a kernel of 1 × 1 for each bias, `valid` (50).
    private static func convolution(to output: String, weights: [Float], bias: [Float]) -> Data {
        let convolution = varint(1, bias.count) + varint(2, 3) + varint(10, 1) + message(20, packed([1, 1])) + message(50, Data())
            + varint(70, 1) + message(90, message(1, floats(weights))) + message(91, message(1, floats(bias)))
        return message(1, message(1, Data(output.utf8)) + message(2, Data("image".utf8)) + message(3, Data(output.utf8)) + message(100, convolution))
    }

    private static func encoded(_ value: Int) -> Data {
        var (value, data) = (UInt64(value), Data())
        repeat {
            data.append(UInt8(value & 0x7F) | (value > 0x7F ? 0x80 : 0))
            value >>= 7
        } while value > 0
        return data
    }

    private static func varint(_ field: Int, _ value: Int) -> Data { encoded(field << 3) + encoded(value) }
    private static func message(_ field: Int, _ body: Data) -> Data { encoded(field << 3 | 2) + encoded(body.count) + body }
    private static func packed(_ values: [Int]) -> Data { values.reduce(Data()) { $0 + encoded($1) } }
    private static func float(_ field: Int, _ value: Float) -> Data { encoded(field << 3 | 5) + floats([value]) }
    private static func floats(_ values: [Float]) -> Data { values.withUnsafeBytes { Data($0) } }
}
