/// One 8-bit class index per pixel, at the scores' resolution, mapped to the photo by one scale. It
/// is what the volume step measures from, what the outlines are drawn from and what is stored (3.9).
public struct FoodMask: Sendable, Codable, Equatable {
    public var size: PixelSize
    /// Photo pixels per mask pixel.
    public var scale: Double
    /// Row-major food-list indices.
    @Packed public var classes: [UInt8]

    public init(size: PixelSize, scale: Double, classes: [UInt8]) {
        precondition(classes.count == size.count, "One class a pixel")
        self.size = size
        self.scale = scale
        self.classes = classes
    }

    public func classAt(x: Int, y: Int) -> Int {
        Int(classes[y * size.width + x])
    }
}
