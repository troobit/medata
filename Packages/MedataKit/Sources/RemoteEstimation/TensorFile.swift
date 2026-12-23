import Foundation

/// One tensor of a tensor file: its name, shape, scalar type and bytes, little-endian.
struct Tensor: Equatable {
    enum Scalar: String, Codable {
        case float16, float32, uint8

        var size: Int {
            switch self {
            case .float16: 2
            case .float32: 4
            case .uint8: 1
            }
        }
    }

    var name: String
    var shape: [Int]
    var scalar: Scalar
    var bytes: Data

    var count: Int {
        shape.reduce(1, *)
    }

    static func float32(_ name: String, shape: [Int], _ values: [Float]) -> Tensor {
        var bytes = Data(capacity: values.count * 4)
        for value in values {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        return Tensor(name: name, shape: shape, scalar: .float32, bytes: bytes)
    }

    static func uint8(_ name: String, shape: [Int], _ values: [UInt8]) -> Tensor {
        Tensor(name: name, shape: shape, scalar: .uint8, bytes: Data(values))
    }

    /// The values as 32-bit floats, from either float type; nil for `uint8`.
    var floats: [Float]? {
        let bytes = [UInt8](bytes)
        let word = { (index: Int, size: Int) in
            (0..<size).reduce(UInt32(0)) { $0 | UInt32(bytes[index * size + $1]) << (8 * $1) }
        }
        switch scalar {
        case .float16: return (0..<count).map { Float(Float16(bitPattern: UInt16(word($0, 2)))) }
        case .float32: return (0..<count).map { Float(bitPattern: word($0, 4)) }
        case .uint8: return nil
        }
    }
}

/// The bundle's tensor file (training design, Tensor file): the bytes `MDT1`, a 32-bit
/// little-endian header length, a JSON header listing each tensor's `name`, `shape`, `type` and
/// `range` (start and end, from the first byte after the header), then the tensors' bytes.
enum TensorFile {
    static let magic = Data("MDT1".utf8)

    private struct Entry: Codable {
        var name: String
        var shape: [Int]
        var type: Tensor.Scalar
        var range: [Int]
    }

    static func write(_ tensors: [Tensor]) -> Data {
        var entries: [Entry] = []
        var body = Data()
        for tensor in tensors {
            entries.append(Entry(name: tensor.name, shape: tensor.shape, type: tensor.scalar, range: [body.count, body.count + tensor.bytes.count]))
            body.append(tensor.bytes)
        }
        let header = (try? JSONEncoder().encode(entries)) ?? Data("[]".utf8)
        var data = magic
        withUnsafeBytes(of: UInt32(header.count).littleEndian) { data.append(contentsOf: $0) }
        return data + header + body
    }

    /// The tensors of `data`; nil where it is not a tensor file, or a tensor's range does not hold
    /// its shape's values.
    static func read(_ data: Data) -> [Tensor]? {
        let data = Data(data)
        guard data.count >= 8, data.prefix(4) == magic else { return nil }
        let length = data[4..<8].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard data.count >= 8 + length, let entries = try? JSONDecoder().decode([Entry].self, from: data[8..<8 + length]) else { return nil }
        let body = data[(8 + length)...]
        var tensors: [Tensor] = []
        for entry in entries {
            guard entry.range.count == 2, let size = byteCount(entry.shape, entry.type) else { return nil }
            let (start, end) = (entry.range[0], entry.range[1])
            guard start >= 0, end >= start, end <= body.count, end - start == size else { return nil }
            let bytes = Data(body[body.startIndex + start..<body.startIndex + end])
            tensors.append(Tensor(name: entry.name, shape: entry.shape, scalar: entry.type, bytes: bytes))
        }
        return tensors
    }

    /// The bytes a shape's values take; nil where a dimension is negative or the count overflows.
    private static func byteCount(_ shape: [Int], _ scalar: Tensor.Scalar) -> Int? {
        var count = scalar.size
        for dimension in shape {
            guard dimension >= 0 else { return nil }
            let (product, overflow) = count.multipliedReportingOverflow(by: dimension)
            if overflow { return nil }
            count = product
        }
        return count
    }
}
