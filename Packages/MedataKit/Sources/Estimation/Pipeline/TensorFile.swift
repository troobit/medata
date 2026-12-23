import Foundation

/// The tensor-file format (training design, Bundles and transfer): the bytes `MDT1`, a 32-bit
/// little-endian header length, a JSON list of the tensors, then their little-endian bytes, row-major.
public struct TensorFile: Sendable {
    public enum Scalar: String, Codable, Sendable {
        case float16, float32, uint8

        var size: Int {
            switch self {
            case .float16: 2
            case .float32: 4
            case .uint8: 1
            }
        }
    }

    public struct Tensor: Sendable {
        public var name: String
        public var shape: [Int]
        public var type: Scalar
        public var bytes: Data
    }

    /// One entry of the header. `range` is where the tensor's bytes begin and end, counted from
    /// the end of the header.
    private struct Entry: Codable {
        var name: String
        var shape: [Int]
        var type: Scalar
        var range: [Int]
    }

    struct Malformed: Error {}

    private static let magic = Data("MDT1".utf8)
    /// The longest side of a tensor read, so that a shape's product cannot overflow.
    private static let longest = 1 << 16

    public var tensors: [Tensor]

    public init(_ tensors: [Tensor]) {
        self.tensors = tensors
    }

    public init(_ file: Data) throws {
        let file = Data(file)
        guard file.count >= 8, file.prefix(4) == Self.magic else { throw Malformed() }
        let length = file.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self))) }
        guard file.count - 8 >= length else { throw Malformed() }
        let body = file[(8 + length)...]
        tensors = try JSONDecoder().decode([Entry].self, from: file[8..<(8 + length)]).map { entry in
            guard entry.range.count == 2, (1...4).contains(entry.shape.count), entry.shape.allSatisfy({ (1..<Self.longest).contains($0) }),
                  let (start, end) = Optional((entry.range[0], entry.range[1])), start >= 0, end <= body.count, start <= end,
                  end - start == entry.shape.reduce(entry.type.size, { $0.multipliedReportingOverflow(by: $1).partialValue })
            else { throw Malformed() }
            return Tensor(name: entry.name, shape: entry.shape, type: entry.type, bytes: Data(body[(body.startIndex + start)..<(body.startIndex + end)]))
        }
    }

    public func encoded() throws -> Data {
        try tensors.reduce(into: header()) { $0.append($1.bytes) }
    }

    /// Everything before the tensors' bytes, which follow it in order. With it a large tensor is
    /// written from its own buffer, with no second copy.
    public func header() throws -> Data {
        var end = 0
        let entries = tensors.map { tensor in
            let start = end
            end += tensor.bytes.count
            return Entry(name: tensor.name, shape: tensor.shape, type: tensor.type, range: [start, end])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let list = try encoder.encode(entries)
        var file = Self.magic
        withUnsafeBytes(of: UInt32(list.count).littleEndian) { file.append(contentsOf: $0) }
        return file + list
    }

    public func tensor(_ name: String) -> Tensor? {
        tensors.first { $0.name == name }
    }
}

extension TensorFile.Tensor {
    public init(_ name: String, shape: [Int], float32 values: [Float]) {
        self.init(name: name, shape: shape, type: .float32, bytes: values.withUnsafeBufferPointer { Data(buffer: $0) })
    }

    /// `values` is the little-endian bytes, as `ClassScores` holds them.
    public init(_ name: String, shape: [Int], float16 values: Data) {
        self.init(name: name, shape: shape, type: .float16, bytes: values)
    }

    public init(_ name: String, shape: [Int], uint8 values: Data) {
        self.init(name: name, shape: shape, type: .uint8, bytes: values)
    }

    /// The values as 32-bit floats; nothing for a tensor of bytes.
    public var floats: [Float]? {
        switch type {
        case .float32: Self.read(bytes, as: Float.self)
        case .float16: Self.read(bytes, as: Float16.self).map(Float.init)
        case .uint8: nil
        }
    }

    /// The values as 16-bit floats; nothing for a tensor of bytes.
    public var halves: [Float16]? {
        switch type {
        case .float32: Self.read(bytes, as: Float.self).map(Float16.init)
        case .float16: Self.read(bytes, as: Float16.self)
        case .uint8: nil
        }
    }

    private static func read<Scalar: BinaryFloatingPoint>(_ bytes: Data, as type: Scalar.Type) -> [Scalar] {
        var values = [Scalar](repeating: 0, count: bytes.count / MemoryLayout<Scalar>.size)
        _ = values.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        return values
    }
}
