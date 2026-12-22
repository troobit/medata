import Foundation

/// A large array of numbers, encoded as its bytes (base64 in JSON) and not as a list of numbers:
/// a depth map holds NaN, which JSON has no number for, and a mask or a score array holds
/// hundreds of thousands of values. The bytes are the platform's, little-endian on every Apple
/// device, so one array has one encoding.
@propertyWrapper
public struct Packed<Element: BitwiseCopyable & Sendable>: Sendable, Codable {
    public var wrappedValue: [Element]

    public init(wrappedValue: [Element]) {
        self.wrappedValue = wrappedValue
    }

    public init(from decoder: Decoder) throws {
        let data = try decoder.singleValueContainer().decode(Data.self)
        let stride = MemoryLayout<Element>.stride
        guard data.count.isMultiple(of: stride) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "\(data.count) bytes is not a whole number of \(Element.self)"
            ))
        }
        wrappedValue = [Element](unsafeUninitializedCapacity: data.count / stride) { buffer, count in
            count = data.copyBytes(to: buffer) / stride
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue.withUnsafeBytes { Data($0) })
    }
}

extension Packed: Equatable where Element: Equatable {}
