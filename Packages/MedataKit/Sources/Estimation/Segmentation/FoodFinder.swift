/// One food the capture shows: every pixel of one class in the top-down mask (3.3).
public struct DetectedFood: Sendable, Codable, Equatable {
    /// From 1, by food-list index, with `Unknown food` last. It is the row's number and the badge's.
    public var number: Int
    /// The class: a food-list index, or `FoodList.unknownFood`.
    public var index: Int

    public init(number: Int, index: Int) {
        self.number = number
        self.index = index
    }

    /// Solid or liquid; nothing for `Unknown food`.
    public var kind: FoodKind? { FoodList.kind(of: index) }

    /// The food-list key; nothing for `Unknown food`.
    public var key: String? { FoodList.isListFood(index) ? FoodList.foods[index].key : nil }
}

/// What `FoodFinder` gives: the masks, the foods, and what it merged away.
public struct FoundFoods: Sendable, Codable, Equatable {
    public var top: FoodMask
    public var oblique: FoodMask?
    public var foods: [DetectedFood]
    public var unsupportedLiquidSeen: Bool
    /// `noFood`, or nothing.
    public var refusal: RefusalReason?
    /// The classes each photo's pixels first had and no longer have, which replay reads (training 8.12).
    public var mergedAwayTop: [Int]
    public var mergedAwayOblique: [Int]
}

/// Turns the segmenter's scores into the capture's foods (estimation design, Detected foods).
/// Pure: the same scores always give the same masks.
public enum FoodFinder {
    public static func find(top: ClassScores, oblique: ClassScores?) -> FoundFoods {
        var topPhoto = Photo(top)
        var obliquePhoto = oblique.map(Photo.init)

        // Step 4: where each photo is one food, the top-down's wins, and a list food over `Unknown food`.
        if let topFood = topPhoto.oneFood, let obliqueFood = obliquePhoto?.oneFood {
            if topFood == FoodList.unknownFood, FoodList.isListFood(obliqueFood) {
                topPhoto.setFoodArea(to: obliqueFood)
            } else {
                obliquePhoto?.setFoodArea(to: topFood)
            }
        }

        // Steps 5 and 6.
        let present = Set(topPhoto.classes.map(Int.init))
        let listFoods = present.filter(FoodList.isListFood).sorted()
        let indices = listFoods + (present.contains(FoodList.unknownFood) ? [FoodList.unknownFood] : [])
        return FoundFoods(
            top: topPhoto.mask(like: top),
            oblique: zip2(obliquePhoto, oblique).map { $0.mask(like: $1) },
            foods: indices.enumerated().map { DetectedFood(number: $0 + 1, index: $1) },
            unsupportedLiquidSeen: present.contains(FoodList.unsupportedLiquid),
            refusal: indices.isEmpty ? .noFood : nil,
            mergedAwayTop: topPhoto.mergedAway,
            mergedAwayOblique: obliquePhoto?.mergedAway ?? []
        )
    }

    private static func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
        if let a, let b { (a, b) } else { nil }
    }

    /// One photo's classes through steps 1 to 3.
    private struct Photo {
        let width: Int
        let height: Int
        var classes: [UInt8]
        /// The food classes present after step 1.
        let first: Set<UInt8>
        /// The food the whole food area took, where step 2 applied.
        var oneFood: Int?

        init(_ scores: ClassScores) {
            width = scores.size.width
            height = scores.size.height
            classes = Self.highest(scores)
            first = Set(classes.filter { FoodList.isFoodArea(Int($0)) })
            oneFood = takeOneFood()
            if oneFood == nil {
                mergeSmallFoods()
            }
        }

        var mergedAway: [Int] {
            first.subtracting(classes).map(Int.init).sorted()
        }

        func mask(like scores: ClassScores) -> FoodMask {
            FoodMask(size: scores.size, photo: scores.photo, classes: classes)
        }

        mutating func setFoodArea(to food: Int) {
            for pixel in classes.indices where FoodList.isFoodArea(Int(classes[pixel])) {
                classes[pixel] = UInt8(food)
            }
        }

        /// Step 1: the highest-scoring class at each pixel; ties to the lower index.
        private static func highest(_ scores: ClassScores) -> [UInt8] {
            let count = scores.size.count
            var classes = [UInt8](repeating: 0, count: count)
            scores.withScores { values in
                var best = Array(values[0..<count])
                for index in 1..<scores.classes {
                    let offset = index * count
                    for pixel in 0..<count where values[offset + pixel] > best[pixel] {
                        best[pixel] = values[offset + pixel]
                        classes[pixel] = UInt8(index)
                    }
                }
            }
            return classes
        }

        /// How many pixels each food class has.
        private func counts() -> [Int] {
            var counts = [Int](repeating: 0, count: FoodList.classCount)
            for index in classes where FoodList.isFoodArea(Int(index)) {
                counts[Int(index)] += 1
            }
            return counts
        }

        /// Step 2: when the largest connected region holds at least 90 % of the food area, every
        /// food-area pixel takes one food: the list food with the most pixels, ties to the lower
        /// index, or `Unknown food` when no pixel has a list food.
        private mutating func takeOneFood() -> Int? {
            let counts = counts()
            let area = counts.reduce(0, +)
            guard area > 0 else { return nil }
            let regions = ConnectedAreas.find(width: width, height: height) { FoodList.isFoodArea(Int(classes[$0])) }
            let largest = regions.map(\.count).max() ?? 0
            guard largest * 10 >= area * 9 else { return nil }

            var food = FoodList.unknownFood
            var most = 0
            for index in FoodList.foods.indices where counts[index] > most {
                food = index
                most = counts[index]
            }
            setFoodArea(to: food)
            return food
        }

        /// Step 3: each food's share of the food area is taken once. Foods under 5 % are handled
        /// in rising order of share; each connected area of such a food goes to the food that
        /// shares the longest border with it, ties to the lower index, and an area that touches no
        /// other food stays.
        private mutating func mergeSmallFoods() {
            let counts = counts()
            let area = counts.reduce(0, +)
            let small = counts.indices
                .filter { counts[$0] > 0 && counts[$0] * 20 < area }
                .sorted { (counts[$0], $0) < (counts[$1], $1) }
            for food in small {
                for pixels in ConnectedAreas.find(width: width, height: height, where: { classes[$0] == UInt8(food) }) {
                    var border = [Int](repeating: 0, count: FoodList.classCount)
                    for pixel in pixels {
                        let (x, y) = (pixel % width, pixel / width)
                        for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < width && ny >= 0 && ny < height {
                            let neighbour = Int(classes[ny * width + nx])
                            if neighbour != food, FoodList.isFoodArea(neighbour) {
                                border[neighbour] += 1
                            }
                        }
                    }
                    var target = food
                    var longest = 0
                    for index in border.indices where border[index] > longest {
                        target = index
                        longest = border[index]
                    }
                    for pixel in pixels {
                        classes[pixel] = UInt8(target)
                    }
                }
            }
        }
    }
}
