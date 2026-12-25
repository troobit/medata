import Foundation
import Testing
@testable import Estimation

/// The tensor-file format (training design, Capture bundle).
struct TensorFileTests {
    private let file = TensorFile([
        .init("depth", shape: [1, 2], float32: [0.5, .infinity]),
        .init(name: "scores", shape: [1, 1, 3], type: .float16, bytes: [Float16(1.5), -2, 65504].withUnsafeBufferPointer { Data(buffer: $0) }),
        .init("mask", shape: [3], uint8: Data([1, 2, 255])),
    ])

    @Test func theBytesAreTheFormatsOwn() throws {
        let encoded = try file.encoded()
        #expect(encoded.prefix(4) == Data("MDT1".utf8))
        let length = Int(encoded[4]) | Int(encoded[5]) << 8 | Int(encoded[6]) << 16 | Int(encoded[7]) << 24
        let header = try #require(try JSONSerialization.jsonObject(with: encoded[8..<(8 + length)]) as? [[String: Any]])
        #expect(header.map { $0["name"] as? String } == ["depth", "scores", "mask"])
        #expect(header.map { $0["type"] as? String } == ["float32", "float16", "uint8"])
        #expect(header.map { $0["shape"] as? [Int] } == [[1, 2], [1, 1, 3], [3]])
        #expect(header.map { $0["range"] as? [Int] } == [[0, 8], [8, 14], [14, 17]])
        // 0.5, ∞; 1.5, −2, 65504; the bytes.
        #expect(Array(encoded.dropFirst(8 + length)) == [0, 0, 0, 0x3F, 0, 0, 0x80, 0x7F, 0, 0x3E, 0, 0xC0, 0xFF, 0x7B, 1, 2, 255])
    }

    /// The same bytes as the Mac's writer gives for these tensors, `Tools/shape/tests/test_tensors.py`.
    @Test func aFileIsTheOneTheMacsWriterGives() throws {
        let written = try TensorFile([
            .init("depth", shape: [1, 3], float32: [0.25, 0.5, 1.5]),
            .init("food", shape: [2, 1], uint8: Data([1, 2])),
            .init("half", shape: [2], float16: [Float16(0.5), 2].withUnsafeBufferPointer { Data(buffer: $0) }),
        ]).encoded()
        let hex = "4d445431ba0000005b7b226e616d65223a226465707468222c2272616e6765223a5b302c31325d2c227368617065223a5b312c335d2c2274797065223a22666c6f61743332227d2c7b226e616d65223a22666f6f64222c2272616e6765223a5b31322c31345d2c227368617065223a5b322c315d2c2274797065223a2275696e7438227d2c7b226e616d65223a2268616c66222c2272616e6765223a5b31342c31385d2c227368617065223a5b325d2c2274797065223a22666c6f61743136227d5d0000803e0000003f0000c03f010200380040"
        #expect(written.map { String(format: "%02x", $0) }.joined() == hex)
    }

    @Test func eachScalarTypeReadsBack() throws {
        let read = try TensorFile(try file.encoded())
        #expect(read.tensors.map(\.shape) == file.tensors.map(\.shape) && read.tensors.map(\.type) == file.tensors.map(\.type))
        #expect(read.tensors.map(\.bytes) == file.tensors.map(\.bytes))
        #expect(read.tensor("depth")?.floats == [0.5, .infinity])
        #expect(read.tensor("scores")?.halves == [1.5, -2, 65504])
        #expect(read.tensor("mask")?.floats == nil)
    }

    /// A file written from the header and each tensor's own buffer is the file.
    @Test func theHeaderThenEachTensorsBytesAreTheFile() throws {
        #expect(try file.tensors.reduce(file.header()) { $0 + $1.bytes } == file.encoded())
    }

    @Test func aFileThatIsCutOrIsNotATensorFileIsRefused() throws {
        let encoded = try file.encoded()
        #expect(throws: (any Error).self) { try TensorFile(encoded.dropLast()) }
        #expect(throws: (any Error).self) { try TensorFile(Data("MDT1".utf8)) }
        #expect(throws: (any Error).self) { try TensorFile(Data("MDT2".utf8) + encoded.dropFirst(4)) }
    }
}
