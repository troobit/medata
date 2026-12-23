import CoreML
import Foundation

/// A small Core ML model written here as its specification (Core ML's `Model.proto`), so a test can run
/// a wrapper through Core ML itself. It is a neural network of one 1 × 1 convolution, each output
/// channel a weighted sum of the image's three channels plus a bias.
struct TinyModel {
    enum Input {
        /// An image tensor, channels by height by width after a batch of one.
        case tensor(name: String)
        /// An RGB image, whose channels reach the network from 0 to 255.
        case image(name: String)
    }

    var input: Input
    var output: String
    var width: Int
    var height: Int
    /// Each output channel's weights for red, green and blue, and its bias.
    var channels: [(red: Float, green: Float, blue: Float, bias: Float)]
    var metadata: [String: String]

    /// Writes the compiled model as `<name>.mlmodelc` in `directory`, as Xcode does for a bundled one.
    @discardableResult
    func compile(as name: String, in directory: URL) async throws -> URL {
        let source = directory.appending(path: "\(name).mlmodel")
        try specification.write(to: source)
        let compiled = try await MLModel.compileModel(at: source)
        let place = directory.appending(path: "\(name).mlmodelc")
        try FileManager.default.moveItem(at: compiled, to: place)
        return place
    }

    // MARK: The specification; the numbers are the fields of Core ML's `Model.proto`

    private var specification: Data {
        let float32 = 65568, rgb = 20
        let inputName: String
        let inputType: Data
        switch input {
        case .tensor(let name):
            inputName = name
            inputType = Self.message(5, Self.array([1, 3, height, width], float32))
        case .image(let name):
            inputName = name
            inputType = Self.message(4, Self.integer(1, width) + Self.integer(2, height) + Self.integer(3, rgb))
        }
        let outputType = Self.message(5, Self.array([1, channels.count, height, width], float32))
        var description = Self.message(1, Self.string(1, inputName) + Self.message(3, inputType))
        description += Self.message(10, Self.string(1, output) + Self.message(3, outputType))
        var userDefined = Data()
        for (key, value) in metadata.sorted(by: { $0.key < $1.key }) {
            userDefined += Self.message(100, Self.string(1, key) + Self.string(2, value))
        }
        description += Self.message(100, userDefined)

        let weights = channels.flatMap { [$0.red, $0.green, $0.blue] }
        var convolution = Self.integer(1, channels.count) + Self.integer(2, 3) + Self.integer(10, 1)
        for field in [20, 30, 40] { convolution += Self.integer(field, 1) + Self.integer(field, 1) }
        convolution += Self.message(50, Data()) + Self.integer(70, 1)
        convolution += Self.message(90, Self.floats(1, weights)) + Self.message(91, Self.floats(1, channels.map(\.bias)))
        let layer = Self.string(1, "mix") + Self.string(2, inputName) + Self.string(3, output) + Self.message(100, convolution)
        // Arrays keep their own shape, and an image is batch by channels by height by width.
        let network = Self.message(1, layer) + Self.integer(5, 1) + Self.integer(6, 1)
        return Self.integer(1, 4) + Self.message(2, description) + Self.message(500, network)
    }

    private static func array(_ shape: [Int], _ type: Int) -> Data {
        shape.reduce(Data()) { $0 + integer(1, $1) } + integer(2, type)
    }

    private static func varint(_ value: Int) -> Data {
        var data = Data()
        var rest = UInt64(value)
        while rest > 0x7F {
            data.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        data.append(UInt8(rest))
        return data
    }

    private static func integer(_ field: Int, _ value: Int) -> Data {
        varint(field << 3) + varint(value)
    }

    private static func message(_ field: Int, _ body: Data) -> Data {
        varint(field << 3 | 2) + varint(body.count) + body
    }

    private static func string(_ field: Int, _ value: String) -> Data {
        message(field, Data(value.utf8))
    }

    private static func floats(_ field: Int, _ values: [Float]) -> Data {
        message(field, values.withUnsafeBytes { Data($0) })
    }
}
