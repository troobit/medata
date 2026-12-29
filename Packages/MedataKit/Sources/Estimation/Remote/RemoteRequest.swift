import Foundation

/// What a remote model is sent (12.2). There is no field for a food's name, mass or carbohydrate
/// as the phone worked them out; the names in the instructions are the whole food list's.
public struct RemoteRequest: Sendable, Codable, Equatable {
    /// One outlined food: its number in the image and its measured volume.
    public struct NumberedVolume: Sendable, Codable, Equatable {
        public var number: Int
        public var cubicCentimetres: Double

        public init(number: Int, cubicCentimetres: Double) {
            self.number = number
            self.cubicCentimetres = cubicCentimetres
        }
    }

    public var wordingVersion: String
    /// The fixed text of the wording version, with the food list.
    public var instructions: String
    /// JPEG, with no metadata.
    public var image: Data
    public var path: CapturePath
    /// Empty after a refusal or a failure (12.8).
    public var foods: [NumberedVolume]
    /// Millimetres per pixel of the image at the resting surface; nothing after a refusal or a failure.
    public var scaleAtSurface: Double?

    public init(
        wordingVersion: String, instructions: String, image: Data, path: CapturePath, foods: [NumberedVolume], scaleAtSurface: Double?
    ) {
        self.wordingVersion = wordingVersion
        self.instructions = instructions
        self.image = image
        self.path = path
        self.foods = foods
        self.scaleAtSurface = scaleAtSurface
    }

    /// The request for one attempt. `scaleAtSurface` is in millimetres per photo pixel. After a
    /// refusal or a failure the photo goes with no outlines, no volumes and no scale (12.8).
    public init(input: CaptureInput, outcome: EstimateOutcome, scaleAtSurface: Double?, database: FoodDatabase) throws {
        var outlined: [RequestImage.Outlined] = []
        var foods: [NumberedVolume] = []
        var scale: Double?
        if case .estimate(let estimate) = outcome {
            for food in estimate.foods {
                guard let volume = food.volume else { continue }
                let index = food.food.flatMap(FoodList.index) ?? FoodList.unknownFood
                outlined.append(RequestImage.Outlined(number: food.number, areas: Outlines.areas(of: index, in: estimate.top)))
                foods.append(NumberedVolume(number: food.number, cubicCentimetres: volume))
            }
            scale = scaleAtSurface
        }
        let image = try RequestImage.render(input.top.photo, orientation: input.top.displayOrientation, outlined: outlined)
        self.init(
            wordingVersion: Self.wording, instructions: Self.instructions(database), image: image.jpeg, path: input.path, foods: foods,
            scaleAtSurface: scale.map { $0 / image.scale }
        )
    }

    /// The words sent beside the image: the capture's own figures.
    public var message: String {
        let number = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX")).grouping(.never)
        var lines = [path == .oneView ? "Capture: one photo from above." : "Capture: measured from this photo and a second one at an angle."]
        if let scaleAtSurface {
            lines.append("Scale at the surface the food rests on: \(scaleAtSurface.formatted(number.precision(.fractionLength(3)))) mm per image pixel.")
        }
        if foods.isEmpty {
            lines.append("No food is outlined and nothing was measured.")
        } else {
            lines.append("Measured volume of each outlined food:")
            lines += foods.map { "\($0.number): \($0.cubicCentimetres.formatted(number.precision(.fractionLength(0)))) cm³" }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: the wording

    /// The version of the wording, recorded with each request (12.9). It changes whenever the
    /// text below, `message` or `RemoteAnswer.schema` does. The food list the text ends with has
    /// its own version, recorded with the meal.
    public static let wording = "1"

    static func instructions(_ database: FoodDatabase) -> String {
        """
        You estimate the food in a photo of a meal, taken from above. Each outlined area with a number is one food found by a phone, \
        and the message gives the volume the phone measured for it.

        Answer with one JSON object holding two lists, `foods` and `added`.

        `foods` has exactly one entry for each number in the message, and is empty when no food is outlined. Each entry has:
        - `number`: the food's number.
        - `name`: a short name for the food as it is on the plate.
        - `closest`: the key of the closest food in the list below, or null when none is close.
        - `grams`: the weight of the food in the outlined area. Weigh it from the measured volume and the food's density, and from \
        what you see.
        - `carbohydrate`: the grams of carbohydrate in it, without fibre. It is never more than `grams`.

        `added` has one entry for each food or drink on the table that no outline covers, and is empty when there is none. When no food \
        is outlined, every food goes in `added`. Each entry has `name`, `closest`, `grams` and `carbohydrate` as above, and:
        - `outline`: at least three points round the food's edge, in order. `x` is the share of the image's width from its left edge and \
        `y` the share of its height from its top edge, each from 0 to 1.

        Leave out plates, cutlery and packaging. Food list, as key: name:
        \(database.foods.prefix(FoodList.foods.count).map { "\($0.id): \($0.name)" }.joined(separator: "\n"))
        """
    }
}
