import Foundation

/// One class index per pixel, at the scores' resolution, mapped to the photo by a single scale.
/// It is what volumes are measured from, what outlines are drawn from and what is stored (3.9).
public struct FoodMask: Sendable, Codable, Equatable {
    public var size: PixelSize
    /// The photo's own size.
    public var photo: PixelSize
    /// One byte per pixel, row-major: the class's food-list index.
    public var classes: Data

    public init(size: PixelSize, photo: PixelSize, classes: [UInt8]) {
        precondition(classes.count == size.count, "a mask holds one class per pixel")
        self.size = size
        self.photo = photo
        self.classes = Data(classes)
    }

    /// Photo pixels per mask pixel.
    public var scale: Double {
        Double(photo.width) / Double(size.width)
    }

    public var indices: [UInt8] { [UInt8](classes) }

    public func classIndex(x: Int, y: Int) -> Int {
        Int(classes[classes.startIndex + y * size.width + x])
    }

    public func count(of index: Int) -> Int {
        classes.reduce(0) { $0 + ($1 == UInt8(index) ? 1 : 0) }
    }
}

/// The connected areas of a set of pixels. Pixels that touch at an edge or a corner are one area.
enum ConnectedAreas {
    /// Each area as its pixel indices, in the order a flood from its first pixel reaches them;
    /// the areas in row-major order of their first pixel.
    static func find(width: Int, height: Int, where isMember: (Int) -> Bool) -> [[Int]] {
        var seen = [Bool](repeating: false, count: width * height)
        var areas: [[Int]] = []
        for start in 0..<(width * height) where !seen[start] && isMember(start) {
            var area = [start]
            seen[start] = true
            var next = 0
            while next < area.count {
                let (x, y) = (area[next] % width, area[next] / width)
                next += 1
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        let neighbour = ny * width + nx
                        if !seen[neighbour], isMember(neighbour) {
                            seen[neighbour] = true
                            area.append(neighbour)
                        }
                    }
                }
            }
            areas.append(area)
        }
        return areas
    }
}
