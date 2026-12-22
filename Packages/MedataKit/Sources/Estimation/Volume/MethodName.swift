/// A method's name: one way of getting a food's volume from a capture (4.10). A string, so a method
/// is added or removed without changing a type, a table or a column (Q31).
public struct MethodName: RawRepresentable, Hashable, Sendable, Codable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}
