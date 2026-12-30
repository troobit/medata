/// One connected area of a food in a mask, in photo pixels: its outline as a closed path, and the
/// point inside it farthest from its edge, where the numbered badge sits (9.2).
public struct FoodArea: Sendable, Equatable {
    /// The corners of the outline in order; the last joins the first.
    public var path: [PixelPoint]
    public var badge: PixelPoint
}

/// The outlines the review draws and the remote request's image carries.
public enum Outlines {
    /// Each connected area of the class, in row-major order of its first pixel. A class with no
    /// pixels gives none.
    public static func areas(of index: Int, in mask: FoodMask) -> [FoodArea] {
        areas(of: [index], in: mask)
    }

    /// The same over the pixels of several classes together, so classes that touch are one area (9.10).
    public static func areas(of indices: Set<Int>, in mask: FoodMask) -> [FoodArea] {
        let classes = mask.indices
        let (width, height) = (mask.size.width, mask.size.height)
        let scale = mask.scale
        return ConnectedAreas.find(width: width, height: height) { indices.contains(Int(classes[$0])) }.map { pixels in
            var inside = [Bool](repeating: false, count: width * height)
            for pixel in pixels {
                inside[pixel] = true
            }
            func isInside(_ x: Int, _ y: Int) -> Bool {
                x >= 0 && x < width && y >= 0 && y < height && inside[y * width + x]
            }
            let path = outline(from: pixels[0], width: width, isInside: isInside)
            let badge = farthestFromEdge(pixels, width: width, isInside: isInside)
            return FoodArea(
                path: path.map { PixelPoint(x: Double($0.x) * scale, y: Double($0.y) * scale) },
                badge: PixelPoint(x: (Double(badge % width) + 0.5) * scale, y: (Double(badge / width) + 0.5) * scale)
            )
        }
    }

    /// Follows the area's outer edge along pixel edges, clockwise as drawn, with the area on the
    /// right, from the top-left corner of its first pixel. Gives each corner where the edge turns.
    private static func outline(from first: Int, width: Int, isInside: (Int, Int) -> Bool) -> [(x: Int, y: Int)] {
        // East, south, west, north: the step, then the pixels ahead on the left and on the right, as offsets from the corner reached.
        let steps = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        let left = [(0, -1), (0, 0), (-1, 0), (-1, -1)]
        let right = [(0, 0), (-1, 0), (-1, -1), (0, -1)]
        let start = (x: first % width, y: first / width)
        var corners = [start]
        var (x, y, heading) = (start.x, start.y, 0)
        repeat {
            x += steps[heading].0
            y += steps[heading].1
            let turned: Int
            if isInside(x + left[heading].0, y + left[heading].1) {
                turned = (heading + 3) % 4
            } else if isInside(x + right[heading].0, y + right[heading].1) {
                turned = heading
            } else {
                turned = (heading + 1) % 4
            }
            if turned != heading, (x, y) != start {
                corners.append((x, y))
            }
            heading = turned
        } while (x, y) != start || heading != 0
        return corners
    }

    /// The area's pixel farthest from any pixel outside it; the first in row-major order among equals.
    private static func farthestFromEdge(_ pixels: [Int], width: Int, isInside: (Int, Int) -> Bool) -> Int {
        let xs = pixels.map { $0 % width }
        let ys = pixels.map { $0 / width }
        // The area's bounding box with one pixel of margin, so the image's edge counts as outside.
        let (left, top) = ((xs.min() ?? 0) - 1, (ys.min() ?? 0) - 1)
        let (boxWidth, boxHeight) = ((xs.max() ?? 0) - left + 2, (ys.max() ?? 0) - top + 2)
        var member = [Bool](repeating: false, count: boxWidth * boxHeight)
        for by in 0..<boxHeight {
            for bx in 0..<boxWidth {
                member[by * boxWidth + bx] = isInside(bx + left, by + top)
            }
        }
        let distances = DistanceField.squaredToOutside(member, width: boxWidth, height: boxHeight)
        var best = pixels[0]
        var farthest = -1.0
        for pixel in pixels.sorted() {
            let distance = distances[(pixel / width - top) * boxWidth + (pixel % width - left)]
            if distance > farthest {
                best = pixel
                farthest = distance
            }
        }
        return best
    }
}

/// Exact distances on a pixel grid.
enum DistanceField {
    /// For each pixel, the squared distance in pixels to the nearest pixel that is not a member;
    /// 0 for a pixel that is not one itself.
    static func squaredToOutside(_ member: [Bool], width: Int, height: Int) -> [Double] {
        // Felzenszwalb and Huttenlocher's transform: along each column, then along each row.
        let far = 1e20
        var field = member.map { $0 ? far : 0 }
        for x in 0..<width {
            let column = lowerEnvelope((0..<height).map { field[$0 * width + x] })
            for y in 0..<height {
                field[y * width + x] = column[y]
            }
        }
        for y in 0..<height {
            field.replaceSubrange((y * width)..<((y + 1) * width), with: lowerEnvelope(Array(field[(y * width)..<((y + 1) * width)])))
        }
        return field
    }

    /// For each position q, the least of `values[p] + (q − p)²` over every p.
    private static func lowerEnvelope(_ values: [Double]) -> [Double] {
        let count = values.count
        var parabolas = [Int](repeating: 0, count: count)
        var bounds = [Double](repeating: 0, count: count + 1)
        var last = 0
        bounds[0] = -.infinity
        bounds[1] = .infinity
        for q in 1..<max(1, count) {
            var crossing: Double
            repeat {
                let p = parabolas[last]
                crossing = ((values[q] + Double(q * q)) - (values[p] + Double(p * p))) / Double(2 * q - 2 * p)
                if crossing <= bounds[last] { last -= 1 } else { break }
            } while true
            last += 1
            parabolas[last] = q
            bounds[last] = crossing
            bounds[last + 1] = .infinity
        }
        var result = [Double](repeating: 0, count: count)
        var current = 0
        for q in 0..<count {
            while bounds[current + 1] < Double(q) { current += 1 }
            let p = parabolas[current]
            result[q] = Double((q - p) * (q - p)) + values[p]
        }
        return result
    }
}
