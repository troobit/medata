import Foundation

/// A food as the request numbers it on the photo, with its measured volume in cm³; no volume after
/// a refusal (12.2, 12.8).
public struct NumberedVolume: Sendable, Codable, Equatable {
    public var number: Int
    public var volume: Double?

    public init(number: Int, volume: Double?) {
        self.number = number
        self.volume = volume
    }
}

/// What is sent to a remote model, and nothing else (12.2): the top-down photo without its metadata,
/// with the on-device outlines drawn and numbered; each numbered food's measured volume; the capture
/// path; the photo's scale at the resting surface; and, in the instructions, the names in the food
/// list. It has no field for a food name, a mass or a carbohydrate figure worked out on the phone.
public struct RemoteRequest: Sendable, Codable, Equatable {
    /// The version of the wording below, recorded with the meal (12.9).
    public static let currentWording = "1"

    public var wordingVersion: String
    /// The fixed text for the wording version, with the food list.
    public var instructions: String
    /// JPEG, with no metadata.
    public var image: Data
    public var path: CapturePath
    /// Every food numbered on the photo, by number; with no volume after a refusal.
    public var foods: [NumberedVolume]
    /// Millimetres per top-down pixel at the resting surface; absent after a refusal.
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

    /// The request for an outcome: after an estimate, the foods the review outlines, each with its
    /// volume, and the scale; after a refusal that allows a request, every food found, with no volume
    /// and no scale (12.8). Nil where no request follows the outcome. Throws where the photo cannot
    /// be decoded or the image encoded.
    public static func make(_ input: CaptureInput, _ outcome: EstimateOutcome, database: FoodDatabase) throws -> RemoteRequest? {
        let estimate: Estimate
        let measured: Bool
        switch outcome {
        case .estimate(let made):
            (estimate, measured) = (made, true)
        case .refused(let reason, let partial?) where reason.allowsRemoteWithoutVolumes:
            (estimate, measured) = (partial, false)
        default:
            return nil
        }
        let foods = estimate.foods.filter { !measured || $0.volume != nil }
        let image = try RequestImage.render(
            input.top.photo, mask: estimate.topMask, foods: foods.map { (number: $0.number, classIndex: $0.classIndex) }
        )
        return RemoteRequest(
            wordingVersion: currentWording, instructions: instructions(database), image: image, path: input.path,
            foods: foods.map { NumberedVolume(number: $0.number, volume: measured ? $0.volume : nil) },
            scaleAtSurface: measured ? estimate.scaleAtSurface : nil
        )
    }

    /// The numbers drawn on the photo, which a valid answer gives one food each (12.3).
    public var numbers: Set<Int> {
        Set(foods.map(\.number))
    }

    /// The measurements as one JSON object, sent beside the photo: the path, the scale and each
    /// food's volume, rounded to a tenth of a cm³ and a thousandth of a millimetre.
    public var measurements: String {
        struct Food: Encodable {
            var number: Int
            var volumeCm3: Double?
        }
        struct Measurements: Encodable {
            var capture: String
            var scaleMillimetresPerPixel: Double?
            var foods: [Food]
        }
        let measurements = Measurements(
            capture: path == .oneView ? "1-view" : "2-view",
            scaleMillimetresPerPixel: scaleAtSurface.map { ($0 * 1000).rounded() / 1000 },
            foods: foods.map { Food(number: $0.number, volumeCm3: $0.volume.map { ($0 * 10).rounded() / 10 }) }
        )
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: (try? encoder.encode(measurements)) ?? Data(), as: UTF8.self)
    }

    /// The fixed instructions of wording version 1, ending with the food list by key and name.
    public static func instructions(_ database: FoodDatabase) -> String {
        let list = database.foods.map { "\($0.id): \($0.name)" }.joined(separator: "\n")
        return """
            You are estimating the carbohydrate in a meal from one photo taken from above. A phone has \
            outlined each food it found and numbered the outlines on the photo. Beside the photo you are \
            given, as JSON, the capture path, the photo's scale at the surface the food rests on in \
            millimetres per pixel, and each numbered food's volume in cm³ as the phone measured it. When \
            the phone could not measure, only the numbers are given.

            For each numbered food give:
            - "number": its number on the photo
            - "name": what the food is, in a few words
            - "closest": the key of the closest food in the list below, or null where none is close
            - "grams": its mass in grams
            - "carbohydrate": its available carbohydrate in grams

            Where the photo shows food that no outline covers, give it under "added" with the same fields \
            but no number, and an "outline": at least three points around it, each {"x": …, "y": …}, \
            from 0 to 1 across and down the photo as sent.

            Answer with one JSON object and nothing else, in this form:
            {"foods": [{"number": 1, "name": "…", "closest": "…", "grams": 0, "carbohydrate": 0}], "added": []}

            Food list (key: name):
            \(list)
            """
    }
}
