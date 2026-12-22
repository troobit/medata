/// A method's name: one way of getting a food's volume from a capture (4.10). A string, so a method
/// is added or removed without changing a type, a table or a column (Q31).
public struct MethodName: RawRepresentable, Hashable, Sendable, Codable, CodingKeyRepresentable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// The methods of the method table (4.10), in its order.
    public static let depth = MethodName("depth")
    public static let fused = MethodName("fused")
    public static let scaled = MethodName("scaled")
    public static let card = MethodName("card")
    public static let stereo = MethodName("stereo")
    public static let own = MethodName("own")
}
