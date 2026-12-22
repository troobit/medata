/// One detected food: all the pixels of one class in the top-down mask (3.3).
public struct DetectedFood: Sendable, Codable, Equatable {
    /// From 1, by food-list index, with `Unknown food` last.
    public var number: Int
    public var classIndex: Int

    public init(number: Int, classIndex: Int) {
        self.number = number
        self.classIndex = classIndex
    }
}

/// A class whose pixels a photo's one-region rule or small-food rule gave to another (steps 2 and 3).
public struct MergedClass: Sendable, Codable, Equatable {
    public var photo: PhotoRole
    public var from: Int
    public var into: Int

    public init(photo: PhotoRole, from: Int, into: Int) {
        self.photo = photo
        self.from = from
        self.into = into
    }
}

/// What `FoodFinder` found in a capture's photos.
public struct FoundFoods: Sendable, Codable {
    public var top: FoodMask
    public var oblique: FoodMask?
    public var foods: [DetectedFood]
    /// Unsupported liquid is in either photo; it gives no food (3.7).
    public var unsupportedLiquidSeen: Bool
    /// The classes merged away, in the order they were, for replay (training 8.12).
    public var merged: [MergedClass]
    /// `noFood` when the top-down photo has no food area (7.1).
    public var refusal: RefusalReason?
}

/// The foods of a capture from the segmenter's scores (3.1, 3.3 to 3.7; estimation design, Detected
/// foods). A photo's food area is its pixels whose class is a food of the list or `Unknown food`.
public enum FoodFinder {
    public static func find(top: ClassScores, oblique: ClassScores?) -> FoundFoods {
        var merged: [MergedClass] = []
        var topMask = classPerPixel(top)
        let topFood = settle(&topMask, as: .topDown, merged: &merged)
        var obliqueMask = oblique.map(classPerPixel)
        var obliqueFood: Int?
        if var mask = obliqueMask {
            obliqueFood = settle(&mask, as: .oblique, merged: &merged)
            obliqueMask = mask
        }
        // Step 4: where each photo is one food, the top-down photo's wins, and a listed food wins
        // over `Unknown food`.
        if let topFood, let obliqueFood, var mask = obliqueMask {
            if topFood == FoodList.unknownFood, obliqueFood != FoodList.unknownFood {
                take(obliqueFood, in: &topMask)
            } else {
                take(topFood, in: &mask)
                obliqueMask = mask
            }
        }
        // Step 5: one food per class left in the top-down mask, numbered by food-list index.
        var present = [Bool](repeating: false, count: 256)
        for value in topMask.classes {
            present[Int(value)] = true
        }
        let foods = (0..<FoodList.classCount).filter { FoodList.isFoodArea($0) && present[$0] }
            .enumerated().map { DetectedFood(number: $0.offset + 1, classIndex: $0.element) }
        let liquid = UInt8(FoodList.unsupportedLiquid)
        return FoundFoods(
            top: topMask, oblique: obliqueMask, foods: foods,
            unsupportedLiquidSeen: present[Int(liquid)] || obliqueMask?.classes.contains(liquid) == true,
            merged: merged,
            refusal: foods.isEmpty ? .noFood : nil   // Step 6.
        )
    }

    /// Step 1: the highest-scoring class at each pixel, ties to the lower index.
    static func classPerPixel(_ scores: ClassScores) -> FoodMask {
        let count = scores.size.count
        let values = scores.values
        var best = Array(values[0..<count])
        var classes = [UInt8](repeating: 0, count: count)
        for index in 1..<scores.classCount {
            let offset = index * count
            for pixel in 0..<count where values[offset + pixel] > best[pixel] {
                best[pixel] = values[offset + pixel]
                classes[pixel] = UInt8(index)
            }
        }
        return FoodMask(size: scores.size, scale: scores.scale, classes: classes)
    }

    /// Steps 2 and 3 in one photo. Returns the photo's one food where step 2 applied.
    static func settle(_ mask: inout FoodMask, as photo: PhotoRole, merged: inout [MergedClass]) -> Int? {
        var classes = mask.classes
        defer { mask.classes = classes }
        let size = mask.size
        var counts = [Int](repeating: 0, count: FoodList.classCount)
        for value in classes where FoodList.isFoodArea(Int(value)) {
            counts[Int(value)] += 1
        }
        let foodArea = counts.reduce(0, +)
        guard foodArea > 0 else { return nil }

        // Step 2: one region of at least 90 % of the food area makes the whole area one food.
        let regions = Areas(size: size) { FoodList.isFoodArea(Int(classes[$0])) }
        if let largest = regions.pixels.map(\.count).max(), largest * 10 >= foodArea * 9 {
            var food = FoodList.unknownFood
            var most = 0
            for index in FoodList.keys.indices where counts[index] > most {
                (food, most) = (index, counts[index])
            }
            for pixel in classes.indices where FoodList.isFoodArea(Int(classes[pixel])) {
                classes[pixel] = UInt8(food)
            }
            for index in counts.indices where index != food && counts[index] > 0 {
                merged.append(MergedClass(photo: photo, from: index, into: food))
            }
            return food
        }

        // Step 3: each area of a food under 5 % goes to the food sharing its longest border. Shares
        // are taken once, before any merge; the smallest food is handled first.
        let small = counts.indices.filter { counts[$0] > 0 && counts[$0] * 20 < foodArea }
            .sorted { (counts[$0], $0) < (counts[$1], $1) }
        for food in small {
            let areas = Areas(size: size) { classes[$0] == UInt8(food) }
            for area in areas.pixels {
                guard let into = longestBorder(of: area, food: food, classes: classes, size: size) else { continue }
                for pixel in area {
                    classes[pixel] = UInt8(into)
                }
                let merge = MergedClass(photo: photo, from: food, into: into)
                if !merged.contains(merge) {
                    merged.append(merge)
                }
            }
        }
        return nil
    }

    /// The food sharing the most 4-connected pixel edges with an area, ties to the lower index; nil
    /// where the area touches no other food.
    private static func longestBorder(of area: [Int], food: Int, classes: [UInt8], size: PixelSize) -> Int? {
        var border = [Int](repeating: 0, count: FoodList.classCount)
        for pixel in area {
            let (x, y) = (pixel % size.width, pixel / size.width)
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
            where nx >= 0 && ny >= 0 && nx < size.width && ny < size.height {
                let neighbour = Int(classes[ny * size.width + nx])
                if neighbour != food, FoodList.isFoodArea(neighbour) {
                    border[neighbour] += 1
                }
            }
        }
        var into: Int?
        var longest = 0
        for index in border.indices where border[index] > longest {
            (into, longest) = (index, border[index])
        }
        return into
    }

    /// Every food-area pixel of a mask takes one food.
    private static func take(_ food: Int, in mask: inout FoodMask) {
        mask.classes = mask.classes.map { FoodList.isFoodArea(Int($0)) ? UInt8(food) : $0 }
    }
}
