import Foundation

/// A photo as 8-bit grey, row-major.
struct GreyImage: Sendable, Equatable {
    var size: PixelSize
    var pixels: [UInt8]

    init(size: PixelSize, pixels: [UInt8]) {
        precondition(pixels.count == size.count, "a grey image holds one byte a pixel")
        self.size = size
        self.pixels = pixels
    }

    /// Luma by the weights 77, 150 and 29 in 256.
    init(_ photo: DecodedPhoto) {
        var pixels = [UInt8](repeating: 0, count: photo.size.count)
        for index in pixels.indices {
            let (red, green, blue) = (Int(photo.rgb[index * 3]), Int(photo.rgb[index * 3 + 1]), Int(photo.rgb[index * 3 + 2]))
            pixels[index] = UInt8((77 * red + 150 * green + 29 * blue + 128) >> 8)
        }
        self.init(size: photo.size, pixels: pixels)
    }

    /// The same view `width` pixels wide. A wider image is averaged down, each pixel the mean of
    /// what it covers; a narrower one is spread bilinearly.
    func resized(toWidth width: Int) -> GreyImage {
        guard size.width != width, size.count > 0 else { return self }
        let height = max(1, Int((Double(size.height) * Double(width) / Double(size.width)).rounded()))
        let columns = Self.taps(from: size.width, to: width)
        let rows = Self.taps(from: size.height, to: height)
        var across = [Double](repeating: 0, count: width * size.height)
        for y in 0..<size.height {
            for x in 0..<width {
                var sum = 0.0
                for tap in columns[x] { sum += tap.weight * Double(pixels[y * size.width + tap.index]) }
                across[y * width + x] = sum
            }
        }
        var result = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0
                for tap in rows[y] { sum += tap.weight * across[tap.index * width + x] }
                result[y * width + x] = UInt8(min(255, max(0, sum.rounded())))
            }
        }
        return GreyImage(size: PixelSize(width: width, height: height), pixels: result)
    }

    /// For each output index along one axis, the source indices it reads and their weights, which sum to 1.
    private static func taps(from length: Int, to count: Int) -> [[(index: Int, weight: Double)]] {
        (0..<count).map { index in
            guard length > count else {
                let sample = Sample(at: index, of: count, in: length)
                return [(index: sample.low, weight: 1 - Double(sample.fraction)), (index: sample.high, weight: Double(sample.fraction))]
            }
            let step = Double(length) / Double(count)
            let (start, end) = (Double(index) * step, min(Double(length), Double(index + 1) * step))
            return (Int(start)..<min(length, Int(end.rounded(.up)))).map { source in
                (index: source, weight: (min(end, Double(source + 1)) - max(start, Double(source))) / (end - start))
            }
        }
    }
}

/// Points placed from two photos (4.21; estimation design, Points placed from two photos). The
/// two camera positions are known, so a point's match can lie only along one line, and no
/// learned matcher is needed.
public enum StereoPoints {
    /// One placed point: where it is in the top-down photo, in photo pixels, and its distance
    /// along the top-down camera's +z in millimetres.
    public struct Point: Sendable, Codable, Equatable {
        public var pixel: PixelPoint
        public var depth: Double

        public init(pixel: PixelPoint, depth: Double) {
            self.pixel = pixel
            self.depth = depth
        }
    }

    /// With this many points or more, `stereo` is worked out (Q39).
    public static let pointsNeeded = 20

    static let width = 640
    static let candidates = 400
    static let spacing = 8
    /// The structure tensor is summed over 7 × 7 pixels.
    static let tensorReach = 3
    /// The patch compared is 11 × 11 pixels.
    static let patchReach = 5
    static let depths = 256
    static let nearest = 200.0
    static let farthest = 600.0
    static let accepted = 0.80
    static let rival = 0.90
    static let rivalDistance = 2.0
    static let surfaceMargin = 0.10
    static let cardMargin = 0.15
    /// The least the camera moves between the two photos, in millimetres (Q59).
    static let leastMove = 50.0

    /// The `stereo` blob: the points as JSON, and no bytes at all where none was placed. The keys
    /// are sorted, so the same points always give the same bytes.
    static func encoded(_ points: [Point]) throws -> Data {
        guard !points.isEmpty else { return Data() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(points)
    }

    static func decoded(_ blob: Data) -> [Point] {
        (try? JSONDecoder().decode([Point].self, from: blob)) ?? []
    }

    /// Whether points can be placed from two photos: tracking held between them, and the camera
    /// moved. A camera tilted where it stands sees every depth at the same place.
    static func isPair(top: ViewInput, oblique: ViewInput) -> Bool {
        top.sessionGeneration == oblique.sessionGeneration && RigidTransform.between(top.pose, oblique.pose).translation.length >= leastMove
    }

    /// Steps 1 to 4. `surface` is the capture's surface pixels, as indices into the top-down
    /// mask; `card` the card's corners in top-down photo pixels.
    public static func place(top: ViewInput, oblique: ViewInput, surface: [Int], card: CardCorners?) throws -> [Point] {
        guard isPair(top: top, oblique: oblique) else { return [] }
        return place(
            top: top, image: GreyImage(try PhotoDecoder.decode(top.photo)), oblique: oblique,
            image: GreyImage(try PhotoDecoder.decode(oblique.photo)), surface: surface, card: card
        )
    }

    static func place(
        top: ViewInput, image topPhoto: GreyImage, oblique: ViewInput, image obliquePhoto: GreyImage, surface: [Int], card: CardCorners?
    ) -> [Point] {
        guard isPair(top: top, oblique: oblique) else { return [] }
        let first = topPhoto.resized(toWidth: width)
        let second = obliquePhoto.resized(toWidth: width)
        let corners = corners(in: first, view: top, surface: surface, card: card)
        guard !corners.isEmpty else { return [] }
        let search = Search(from: top, first, to: oblique, second)
        let back = Search(from: oblique, second, to: top, first)
        let toPhoto = Double(top.size.width) / Double(first.size.width)
        let toPhotoDown = Double(top.size.height) / Double(first.size.height)
        return corners.compactMap { corner in
            let centre = PixelPoint(x: Double(corner.x) + 0.5, y: Double(corner.y) + 0.5)
            // The pixel that holds the match is searched back, and has to lead to the corner.
            guard let found = search.depth(x: corner.x, y: corner.y), let returned = back.depth(x: Int(found.match.x), y: Int(found.match.y)),
                  distance(returned.match, centre) <= rivalDistance
            else { return nil }
            return Point(pixel: PixelPoint(x: centre.x * toPhoto, y: centre.y * toPhotoDown), depth: found.depth)
        }
    }

    private static func distance(_ a: PixelPoint, _ b: PixelPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    // MARK: step 1

    /// The strongest corners of the top-down image, at least 8 pixels apart, strongest first.
    static func corners(in image: GreyImage, view: ViewInput, surface: [Int], card: CardCorners?) -> [(x: Int, y: Int)] {
        let (width, height) = (image.size.width, image.size.height)
        let margin = patchReach
        guard width > 2 * margin, height > 2 * margin else { return [] }
        let allowed = region(image.size, view: view, surface: surface, card: card)
        let strength = strengths(image)
        var ranked: [Int] = []
        for y in margin..<(height - margin) {
            for x in margin..<(width - margin) where allowed[y * width + x] && strength[y * width + x] > 0 {
                ranked.append(y * width + x)
            }
        }
        ranked.sort { strength[$0] != strength[$1] ? strength[$0] > strength[$1] : $0 < $1 }

        var taken = [Bool](repeating: false, count: width * height)
        var chosen: [(x: Int, y: Int)] = []
        for pixel in ranked where !taken[pixel] {
            let (x, y) = (pixel % width, pixel / width)
            chosen.append((x, y))
            if chosen.count == candidates { break }
            // Every pixel nearer than the spacing is closed to later corners.
            for ny in max(0, y - spacing + 1)...min(height - 1, y + spacing - 1) {
                for nx in max(0, x - spacing + 1)...min(width - 1, x + spacing - 1)
                where (nx - x) * (nx - x) + (ny - y) * (ny - y) < spacing * spacing {
                    taken[ny * width + nx] = true
                }
            }
        }
        return chosen
    }

    /// Where a corner may be: in the food area or the surface pixels' bounding box grown by 10 %,
    /// and outside the card's area grown by 15 %.
    private static func region(_ size: PixelSize, view: ViewInput, surface: [Int], card: CardCorners?) -> [Bool] {
        let mask = view.mask
        let classes = mask.indices
        guard mask.size.count > 0 else { return [Bool](repeating: false, count: size.count) }
        var box: (minX: Double, maxX: Double, minY: Double, maxY: Double)?
        if !surface.isEmpty {
            let xs = surface.map { Double($0 % mask.size.width) + 0.5 }
            let ys = surface.map { Double($0 / mask.size.width) + 0.5 }
            let (minX, maxX, minY, maxY) = (xs.min() ?? 0, xs.max() ?? 0, ys.min() ?? 0, ys.max() ?? 0)
            let (growX, growY) = ((maxX - minX) * surfaceMargin / 2, (maxY - minY) * surfaceMargin / 2)
            box = (minX - growX, maxX + growX, minY - growY, maxY + growY)
        }
        let blanked = card?.grown(by: cardMargin)
        let (toMaskX, toMaskY) = (Double(mask.size.width) / Double(size.width), Double(mask.size.height) / Double(size.height))
        let (toPhotoX, toPhotoY) = (Double(view.size.width) / Double(size.width), Double(view.size.height) / Double(size.height))
        var allowed = [Bool](repeating: false, count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let (centreX, centreY) = (Double(x) + 0.5, Double(y) + 0.5)
                let (maskX, maskY) = (centreX * toMaskX, centreY * toMaskY)
                let isFood = FoodList.isFoodArea(Int(classes[min(mask.size.height - 1, Int(maskY)) * mask.size.width + min(mask.size.width - 1, Int(maskX))]))
                let inBox = box.map { maskX >= $0.minX && maskX <= $0.maxX && maskY >= $0.minY && maskY <= $0.maxY } ?? false
                guard isFood || inBox else { continue }
                if let blanked, blanked.contains(PixelPoint(x: centreX * toPhotoX, y: centreY * toPhotoY)) { continue }
                allowed[y * size.width + x] = true
            }
        }
        return allowed
    }

    /// The smaller eigenvalue of the 7 × 7 structure tensor at every pixel; 0 near the edge.
    private static func strengths(_ image: GreyImage) -> [Double] {
        let (width, height) = (image.size.width, image.size.height)
        let pixels = image.pixels
        var products = [[Double]](repeating: [Double](repeating: 0, count: width * height), count: 3)
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let pixel = y * width + x
                let dx = (Double(pixels[pixel + 1]) - Double(pixels[pixel - 1])) / 2
                let dy = (Double(pixels[pixel + width]) - Double(pixels[pixel - width])) / 2
                products[0][pixel] = dx * dx
                products[1][pixel] = dx * dy
                products[2][pixel] = dy * dy
            }
        }
        // Each product summed over the window, along the rows and then down the columns.
        let reach = tensorReach
        let sums = products.map { values -> [Double] in
            var across = [Double](repeating: 0, count: width * height)
            for y in 0..<height {
                for x in reach..<(width - reach) {
                    var sum = 0.0
                    for offset in -reach...reach { sum += values[y * width + x + offset] }
                    across[y * width + x] = sum
                }
            }
            var down = [Double](repeating: 0, count: width * height)
            for y in reach..<(height - reach) {
                for x in 0..<width {
                    var sum = 0.0
                    for offset in -reach...reach { sum += across[(y + offset) * width + x] }
                    down[y * width + x] = sum
                }
            }
            return down
        }
        var strength = [Double](repeating: 0, count: width * height)
        for pixel in strength.indices {
            let (a, b, c) = (sums[0][pixel], sums[1][pixel], sums[2][pixel])
            strength[pixel] = (a + c) / 2 - (((a - c) / 2) * ((a - c) / 2) + b * b).squareRoot()
        }
        return strength
    }

    // MARK: steps 2 and 3

    /// The search along one line of `second` for the depth of one pixel of `first`.
    struct Search {
        let first: GreyImage
        let second: GreyImage
        let firstLens: LensParameters
        let secondLens: LensParameters
        /// From the first camera's frame to the second's.
        let between: RigidTransform
        /// `World.up` in the first camera's frame: the normal of a horizontal plane.
        let up: Vector3

        init(from view: ViewInput, _ first: GreyImage, to other: ViewInput, _ second: GreyImage) {
            self.first = first
            self.second = second
            firstLens = view.lens.scaled(to: first.size)
            secondLens = other.lens.scaled(to: second.size)
            between = RigidTransform.between(view.pose, other.pose)
            up = view.pose.worldFromCamera.inverse().rotate(World.up)
        }

        /// Where the second photo shows a point of its camera's frame; nothing behind the camera.
        private func position(_ point: Vector3) -> PixelPoint? {
            guard point.z > 0 else { return nil }
            return PixelPoint(x: secondLens.fx * point.x / point.z + secondLens.cx, y: secondLens.fy * point.y / point.z + secondLens.cy)
        }

        /// The second image at a position, bilinear; nothing outside it.
        private func sample(_ at: PixelPoint) -> Double? {
            let (px, py) = (at.x - 0.5, at.y - 0.5)
            let (width, height) = (second.size.width, second.size.height)
            guard px >= 0, py >= 0, px <= Double(width - 1), py <= Double(height - 1) else { return nil }
            let (x0, y0) = (min(width - 2, Int(px)), min(height - 2, Int(py)))
            let (fx, fy) = (px - Double(x0), py - Double(y0))
            let index = y0 * width + x0
            let upper = Double(second.pixels[index]) * (1 - fx) + Double(second.pixels[index + 1]) * fx
            let lower = Double(second.pixels[index + width]) * (1 - fx) + Double(second.pixels[index + width + 1]) * fx
            return upper * (1 - fy) + lower * fy
        }

        /// Steps 2 and 3, but for the search back, for a pixel of the first image: its depth in mm
        /// and where the second photo shows it. Nothing where the pixel's patch leaves the first image.
        func depth(x: Int, y: Int) -> (depth: Double, match: PixelPoint)? {
            let reach = StereoPoints.patchReach
            guard x >= reach, y >= reach, x < first.size.width - reach, y < first.size.height - reach else { return nil }
            // The patch about its mean, and each of its pixels' rays turned into the second camera's frame.
            var patch: [Double] = []
            var turned: [Vector3] = []
            var along: [Double] = []
            for dy in -reach...reach {
                for dx in -reach...reach {
                    patch.append(Double(first.pixels[(y + dy) * first.size.width + x + dx]))
                    let ray = firstLens.ray(x: Double(x + dx) + 0.5, y: Double(y + dy) + 0.5)
                    turned.append(between.rotate(ray))
                    along.append(up.dot(ray))
                }
            }
            let count = Double(patch.count)
            let mean = patch.reduce(0, +) / count
            patch = patch.map { $0 - mean }
            let norm = patch.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 0 else { return nil }
            let centre = patch.count / 2
            let shift = between.translation

            let total = StereoPoints.depths
            let (nearInverse, farInverse) = (1 / StereoPoints.nearest, 1 / StereoPoints.farthest)
            let step = (farInverse - nearInverse) / Double(total - 1)
            // A depth at which the patch leaves the second photo has no score: it is passed over.
            var scores = [Double](repeating: .nan, count: total)
            var matches = [PixelPoint](repeating: PixelPoint(x: 0, y: 0), count: total)
            for index in 0..<total {
                // A horizontal plane through the pixel's point at this depth: `up · X` is one value on it.
                let level = along[centre] / (nearInverse + Double(index) * step)
                var (sum, squares, product) = (0.0, 0.0, 0.0)
                var whole = true
                for pixel in patch.indices {
                    // The patch pixel's ray meets the plane at ray × (level ÷ up · ray).
                    guard let at = position(turned[pixel] * (level / along[pixel]) + shift), let value = sample(at) else {
                        whole = false
                        break
                    }
                    if pixel == centre { matches[index] = at }
                    sum += value
                    squares += value * value
                    product += patch[pixel] * value
                }
                let spread = squares - sum * sum / count
                if whole, spread > 1e-9 { scores[index] = product / (norm * spread.squareRoot()) }
            }

            // Step 3: the best score, with no rival elsewhere on the line.
            var best = -1
            for index in 0..<total where scores[index].isFinite && (best < 0 || scores[index] > scores[best]) { best = index }
            guard best > 0, best < total - 1, scores[best] >= StereoPoints.accepted else { return nil }
            for index in 0..<total where scores[index].isFinite && scores[index] > StereoPoints.rival * scores[best] {
                if distance(matches[index], matches[best]) > StereoPoints.rivalDistance { return nil }
            }
            // Refined by a parabola through the neighbours, where both have a score.
            let (before, peak, after) = (scores[best - 1], scores[best], scores[best + 1])
            let curve = before - 2 * peak + after
            let offset = curve < 0 ? 0.5 * (before - after) / curve : 0
            let depth = 1 / (nearInverse + (Double(best) + offset) * step)
            return position(turned[centre] * depth + shift).map { (depth, $0) }
        }
    }
}
