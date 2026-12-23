import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Estimation

/// Remote requests, answers and their application (12.2–12.4, 12.6, 12.8, 12.12, 13.4).
enum Remote {
    static let model = "claude-sonnet-5-5"
    static let size = PixelSize(width: 320, height: 240)

    /// The bundled list, read from the app's resources.
    static let bundledList = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../Medata/Resources/remote-models.json")

    /// A mask at half the photo's size: white rice on the left, chicken lower right and an unknown
    /// food at the top right.
    static func mask() -> FoodMask {
        let size = PixelSize(width: size.width / 2, height: size.height / 2)
        return FoodMask(size: size, scale: 2, classes: (0..<size.count).map { pixel in
            let (x, y) = (pixel % size.width, pixel / size.width)
            if (20..<70).contains(x), (20..<60).contains(y) { return UInt8(Scores.rice) }
            if (100..<140).contains(x), (60..<100).contains(y) { return UInt8(Scores.chicken) }
            if (100..<140).contains(x), (5..<30).contains(y) { return UInt8(Scores.unknown) }
            return UInt8(Scores.background)
        })
    }

    /// Rice 200 cm³, chicken 100 cm³ and an unknown food with no volume, measured at 0.84 mm a pixel.
    static func estimate() -> Estimate {
        var estimate = Estimates.make([(Scores.rice, 200), (Scores.chicken, 100), (Scores.unknown, nil)])
        estimate.photoSize = size
        estimate.topMask = mask()
        estimate.scaleAtSurface = 0.84
        return estimate
    }

    /// A grey top-down photo carrying a place, a comment and an orientation in its metadata.
    static func input() -> CaptureInput {
        var input = Captures.input(.oneView, size: size)
        let image = Photos.image(width: size.width, height: size.height) { _, _ in (120, 120, 120) }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 53.35, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Lunch at home"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Apple"],
            kCGImagePropertyOrientation: 6,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        input.top.photo = data as Data
        return input
    }

    static func food(_ number: Int?, closest: String? = "white_rice", grams: Double = 150, carbohydrate: Double = 42) -> RemoteFood {
        RemoteFood(number: number, name: "Basmati rice", closest: closest, grams: grams, carbohydrate: carbohydrate, outline: nil)
    }

    static func record(applied: AppliedBy? = nil, way: RemoteWay? = nil) -> RemoteRecord {
        RemoteRecord(
            provider: "anthropic", modelIdentifier: model, tag: "sonnet5.5", wordingVersion: RemoteRequest.currentWording,
            sentAt: Captures.at, duration: 3200, inputTokens: 1400, outputTokens: 180, answer: "{}", outcome: .answered,
            applied: applied, way: way, reason: nil
        )
    }

    /// The colour at a photo point, as red, green and blue.
    static func colour(_ photo: DecodedPhoto, x: Int, y: Int) -> (Int, Int, Int) {
        let index = (y * photo.size.width + x) * 3
        return (Int(photo.rgb[index]), Int(photo.rgb[index + 1]), Int(photo.rgb[index + 2]))
    }
}

@Suite("Remote model list")
struct RemoteModelListTests {
    @Test("The bundled list holds Anthropic and OpenAI entries with every field and one default")
    func bundled() throws {
        let list = try RemoteModelList.load(Data(contentsOf: Remote.bundledList))
        #expect(Set(list.providers) == [.anthropic, .openai])
        #expect(list.models.filter(\.isDefault).count == 1)
        #expect(Set(list.models.map(\.id)).count == list.models.count)
        for model in list.models {
            #expect(!model.id.isEmpty && !model.modelIdentifier.isEmpty && !model.displayName.isEmpty)
            #expect(!model.tag.isEmpty && model.tag == model.tag.lowercased())
        }
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: Remote.bundledList)) as? [String: [[String: Any]]])
        for entry in try #require(json["models"]) {
            #expect(Set(entry.keys) == ["id", "provider", "modelIdentifier", "displayName", "tag", "isDefault"])
        }
    }

    @Test("A list without exactly one default does not load", arguments: [0, 2])
    func defaults(count: Int) throws {
        let models = (0..<2).map { index in
            RemoteModel(
                id: "m\(index)", provider: .anthropic, modelIdentifier: "m\(index)", displayName: "M\(index)", tag: "m\(index)",
                isDefault: index < count
            )
        }
        let data = try JSONEncoder().encode(RemoteModelList(models: models))
        #expect(throws: RemoteModelListError.defaults(count)) { try RemoteModelList.load(data) }
    }

    @Test("A selection no longer in the list is the default")
    func selection() throws {
        let list = try RemoteModelList.load(Data(contentsOf: Remote.bundledList))
        let other = try #require(list.models.first { !$0.isDefault })
        #expect(list.model(id: other.id) == other)
        #expect(list.model(id: "retired-model") == list.defaultModel)
        #expect(list.model(id: nil) == list.defaultModel)
    }
}

@Suite("Remote request")
struct RemoteRequestTests {
    @Test("After an estimate the request holds each outlined food's volume, the path, the scale and the food list")
    func afterEstimate() throws {
        let request = try #require(try RemoteRequest.make(Remote.input(), .estimate(Remote.estimate()), database: Estimates.database))
        #expect(request.wordingVersion == "1")
        #expect(request.path == .oneView)
        #expect(request.foods == [NumberedVolume(number: 1, volume: 200), NumberedVolume(number: 2, volume: 100)])
        #expect(request.numbers == [1, 2])
        #expect(request.scaleAtSurface == 0.84)
        #expect(request.instructions == RemoteRequest.instructions(Estimates.database))
        for food in Estimates.database.foods {
            #expect(request.instructions.contains("\(food.id): \(food.name)"))
        }
        #expect(
            request.measurements
                == #"{"capture":"1-view","foods":[{"number":1,"volume_cm3":200},{"number":2,"volume_cm3":100}],"scale_millimetres_per_pixel":0.84}"#
        )
    }

    @Test("The encoded request has no field for an on-device name, mass or carbohydrate")
    func nothingWorkedOut() throws {
        let estimate = Remote.estimate()
        let request = try #require(try RemoteRequest.make(Remote.input(), .estimate(estimate), database: Estimates.database))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(json.keys) == ["wordingVersion", "instructions", "image", "path", "foods", "scaleAtSurface"])
        for food in try #require(json["foods"] as? [[String: Any]]) {
            #expect(Set(food.keys).isSubset(of: ["number", "volume"]))
        }
        let rice = try #require(estimate.foods.first)
        let mass = try #require(rice.mass), carbohydrate = try #require(rice.carbohydrate)
        for figure in [String(format: "%g", mass), String(format: "%.1f", carbohydrate), rice.name] {
            #expect(!request.measurements.contains(figure))
        }
    }

    @Test("The image is a JPEG of the photo in sensor orientation with no metadata")
    func noMetadata() throws {
        let request = try #require(try RemoteRequest.make(Remote.input(), .estimate(Remote.estimate()), database: Estimates.database))
        let source = try #require(CGImageSourceCreateWithData(request.image as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyExifDictionary] == nil)
        #expect(properties[kCGImagePropertyTIFFDictionary] == nil)
        #expect(properties[kCGImagePropertyIPTCDictionary] == nil)
        // Before the scan: the JFIF header and the tables, and no APP1 to APP15 or comment segment.
        let bytes = [UInt8](request.image)
        var markers: [UInt8] = []
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF, bytes[index + 1] != 0xDA {
            markers.append(bytes[index + 1])
            index += 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
        }
        #expect(markers.contains(0xE0) && markers.contains(0xC0))
        #expect(!markers.contains { (0xE1...0xEF).contains($0) || $0 == 0xFE })
        #expect(properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == Remote.size.width)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == Remote.size.height)
    }

    @Test("Each numbered food is outlined and badged where the review's outlines put them; a food without a number is not")
    func outlinesAndBadges() throws {
        let request = try #require(try RemoteRequest.make(Remote.input(), .estimate(Remote.estimate()), database: Estimates.database))
        let photo = try PhotoDecoder.decode(request.image)
        let mask = Remote.mask()
        for food in [Scores.rice, Scores.chicken] {
            let area = try #require(Outlines.areas(of: food, in: mask).first)
            // The middle of the outline's first edge is white; the badge's disc beside its number is dark.
            let (start, end) = (area.path[0], area.path[1])
            let edge = Remote.colour(photo, x: Int((start.x + end.x) / 2 * mask.scale), y: Int((start.y + end.y) / 2 * mask.scale))
            #expect(edge.0 > 200 && edge.1 > 200 && edge.2 > 200)
            let disc = Remote.colour(photo, x: Int(area.badge.x * mask.scale) + 7, y: Int(area.badge.y * mask.scale))
            #expect(disc.0 < 70 && disc.1 < 70 && disc.2 < 70)
        }
        let unknown = try #require(Outlines.areas(of: Scores.unknown, in: mask).first)
        let (start, end) = (unknown.path[0], unknown.path[1])
        let edge = Remote.colour(photo, x: Int((start.x + end.x) / 2 * mask.scale), y: Int((start.y + end.y) / 2 * mask.scale))
        #expect(abs(edge.0 - 120) < 12 && abs(edge.1 - 120) < 12 && abs(edge.2 - 120) < 12)
    }

    @Test("After a refusal that allows a request it holds every food found, with no volume and no scale")
    func afterRefusal() throws {
        let outcome = EstimateOutcome.refused(.noScale, partial: Remote.estimate())
        let request = try #require(try RemoteRequest.make(Remote.input(), outcome, database: Estimates.database))
        #expect(request.foods == [1, 2, 3].map { NumberedVolume(number: $0, volume: nil) })
        #expect(request.scaleAtSurface == nil)
        #expect(request.measurements == #"{"capture":"1-view","foods":[{"number":1},{"number":2},{"number":3}]}"#)
    }

    @Test("No request follows a refusal that allows none, a refusal with nothing found, or a failure")
    func noRequest() throws {
        let outcomes: [EstimateOutcome] = [
            .refused(.noFood, partial: Remote.estimate()), .refused(.tooTilted, partial: Remote.estimate()),
            .refused(.noScale, partial: nil), .failed(kind: nil),
        ]
        for outcome in outcomes {
            #expect(try RemoteRequest.make(Remote.input(), outcome, database: Estimates.database) == nil)
        }
    }
}

@Suite("Remote answer validation")
struct RemoteAnswerTests {
    let numbers: Set<Int> = [1, 2]

    /// An answer for foods 1 and 2, with `first` added to the first food's fields.
    func answer(_ first: String = "", added: String? = nil) -> String {
        let foods = #"[{"number":1,"name":"Rice","grams":150,"carbohydrate":42\#(first)},{"number":2,"name":"Chicken","grams":90,"carbohydrate":0}]"#
        return #"{"foods":\#(foods)\#(added.map { #","added":\#($0)"# } ?? "")}"#
    }

    @Test("The smallest valid answer: each number once, with a name, grams and carbohydrate")
    func smallest() throws {
        let answer = try RemoteAnswer.validate(answer(), numbers: numbers)
        #expect(answer.foods.map(\.number) == [1, 2])
        #expect(answer.foods[0] == RemoteFood(number: 1, name: "Rice", closest: nil, grams: 150, carbohydrate: 42, outline: nil))
        #expect(answer.added.isEmpty)
    }

    @Test("One Markdown code fence around the answer is read through")
    func fenced() throws {
        let answer = try RemoteAnswer.validate("```json\n\(answer())\n```", numbers: numbers)
        #expect(answer.foods.count == 2)
    }

    @Test("An added food keeps its outline; a numbered food's outline is dropped")
    func outlines() throws {
        let outline = #"[{"x":0.1,"y":0.1},{"x":0.3,"y":0.1},{"x":0.2,"y":0.4}]"#
        let added = #"[{"name":"Peas","closest":"chicken","grams":40,"carbohydrate":4,"outline":\#(outline)}]"#
        let answer = try RemoteAnswer.validate(answer(#","outline":\#(outline)"#, added: added), numbers: numbers)
        #expect(answer.foods[0].outline == nil)
        #expect(answer.added.first?.outline?.count == 3)
        #expect(answer.added.first?.number == nil)
    }

    @Test("Text that does not parse as the answer", arguments: [
        "Sorry, I can't tell.", #"{"foods":"rice"}"#, #"{"foods":[{"name":"Rice","grams":1,"carbohydrate":1}]}"#,
        #"{"foods":[{"number":1,"name":"Rice","grams":1e999,"carbohydrate":1}]}"#,
    ])
    func unparsable(text: String) {
        #expect(throws: RemoteAnswerRejection.unparsable) { try RemoteAnswer.validate(text, numbers: [1]) }
    }

    @Test("A number not sent, a number left out and a number given twice")
    func numbering() {
        #expect(throws: RemoteAnswerRejection.unsentNumber(3)) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""number":2"#, with: #""number":3"#), numbers: numbers)
        }
        #expect(throws: RemoteAnswerRejection.missingNumber(2)) {
            try RemoteAnswer.validate(#"{"foods":[{"number":1,"name":"Rice","grams":1,"carbohydrate":0}]}"#, numbers: numbers)
        }
        #expect(throws: RemoteAnswerRejection.repeatedNumber(1)) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""number":2"#, with: #""number":1"#), numbers: numbers)
        }
    }

    @Test("An empty name and a closest food outside the list")
    func naming() {
        #expect(throws: RemoteAnswerRejection.emptyName) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""name":"Rice""#, with: #""name":"  ""#), numbers: numbers)
        }
        #expect(throws: RemoteAnswerRejection.unknownFood("basmati")) {
            try RemoteAnswer.validate(answer(#","closest":"basmati""#), numbers: numbers)
        }
    }

    @Test("Grams negative or above 9,999", arguments: ["-1", "10000"])
    func grams(value: String) {
        #expect(throws: RemoteAnswerRejection.grams) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""grams":150"#, with: #""grams":\#(value)"#), numbers: numbers)
        }
    }

    @Test("Carbohydrate negative or above 9,999", arguments: ["-1", "10000"])
    func carbohydrate(value: String) {
        #expect(throws: RemoteAnswerRejection.carbohydrate) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""carbohydrate":42"#, with: #""carbohydrate":\#(value)"#), numbers: numbers)
        }
    }

    @Test("Carbohydrate above grams")
    func carbohydrateAboveGrams() {
        #expect(throws: RemoteAnswerRejection.carbohydrateAboveGrams) {
            try RemoteAnswer.validate(answer().replacingOccurrences(of: #""carbohydrate":42"#, with: #""carbohydrate":151"#), numbers: numbers)
        }
    }

    @Test("An added food's outline missing, of fewer than three points, or outside the unit square", arguments: [
        "", #","outline":[{"x":0.1,"y":0.1},{"x":0.3,"y":0.1}]"#, #","outline":[{"x":0.1,"y":0.1},{"x":1.2,"y":0.1},{"x":0.2,"y":0.4}]"#,
        #","outline":[{"x":0.1,"y":-0.1},{"x":0.3,"y":0.1},{"x":0.2,"y":0.4}]"#,
    ])
    func addedOutline(outline: String) {
        let added = #"[{"name":"Peas","grams":40,"carbohydrate":4\#(outline)}]"#
        #expect(throws: RemoteAnswerRejection.outline) { try RemoteAnswer.validate(answer(added: added), numbers: numbers) }
    }
}

@Suite("Remote application")
struct RemoteApplicationTests {
    let model = Remote.model

    func order(_ entries: [OrderEntry]) -> PathOrder {
        PathOrder(entries: entries, bounds: [:], setByUser: false)
    }

    @Test("An entry of the model above the chosen method applies the answer before the review in its way")
    func applied() {
        let decision = RemoteApplication.decide(
            order: order([.remote(modelIdentifier: model, way: .named), .method(.depth), .remote(modelIdentifier: model, way: .whole)]),
            chosen: .depth, model: model
        )
        #expect(decision == .apply(.named))
    }

    @Test("With two entries above the chosen method, the higher one's way")
    func higherEntry() {
        let decision = RemoteApplication.decide(
            order: order([.remote(modelIdentifier: model, way: .whole), .remote(modelIdentifier: model, way: .named), .method(.own)]),
            chosen: .own, model: model
        )
        #expect(decision == .apply(.whole))
    }

    @Test("With the model's entries only below the chosen method, the answer is held for its highest entry's way")
    func heldBelow() {
        let decision = RemoteApplication.decide(
            order: order([.method(.depth), .remote(modelIdentifier: model, way: .named), .remote(modelIdentifier: model, way: .whole)]),
            chosen: .depth, model: model
        )
        #expect(decision == .hold(use: .named))
    }

    @Test("Another model's entry does not count; with none of this model's, Use applies the answer whole")
    func heldWhole() {
        let decision = RemoteApplication.decide(
            order: order([.remote(modelIdentifier: "gpt-6.3-astra", way: .named), .method(.depth)]), chosen: .depth, model: model
        )
        #expect(decision == .hold(use: .whole))
    }
}

@Suite("Applying a remote answer")
struct MealDraftRemoteTests {
    let answer = RemoteAnswer(foods: [Remote.food(1)], added: [])

    /// `MealDrafts.estimate()`, whose order bounds the model's `named` entry at 0.22.
    func draft() -> MealDraft {
        MealDraft(input: Captures.input(.twoView), estimate: MealDrafts.estimate(), corrections: [], remote: Remote.record())
    }

    @Test("One correction by the exact model identifier, the tier from the remote entry's bound, and nothing measured changed")
    func apply() throws {
        var draft = draft()
        let before = draft.estimate
        let correction = draft.apply(answer: answer, way: .named, by: .order, at: Estimates.at, database: Estimates.database)
        #expect(draft.corrections == [correction])
        #expect(correction.author == .model(identifier: Remote.model))
        #expect(correction.change == .remote(RemoteApplication(way: .named, tag: "sonnet5.5", answer: answer)))
        #expect(draft.remote?.applied == .order && draft.remote?.way == .named)
        let total = try #require(MealState(estimate: draft.estimate, corrections: draft.corrections, database: Estimates.database).totals.carbohydrate)
        #expect(draft.estimate.tierBound == 0.22)
        #expect(draft.estimate.tier == Confidence.tier(bound: 0.22, carbohydrate: total))
        var unchanged = draft.estimate
        unchanged.tier = before.tier
        unchanged.tierBound = before.tierBound
        #expect(unchanged == before)
        #expect(draft.estimate.topMask == before.topMask && draft.estimate.obliqueMask == before.obliqueMask)
        #expect(draft.estimate.confidence == before.confidence && draft.estimate.degraded == before.degraded)
    }

    @Test("With no bound for the remote entry there is no tier")
    func noBound() {
        var draft = draft()
        draft.apply(answer: answer, way: .whole, by: .user, at: Estimates.at, database: Estimates.database)
        #expect(draft.estimate.tier == nil && draft.estimate.tierBound == nil)
        #expect(draft.remote?.applied == .user && draft.remote?.way == .whole)
    }

    @Test("An entry above the chosen method applies the answer before the review")
    func appliedBeforeReview() throws {
        var estimate = MealDrafts.estimate()
        estimate.order = PathOrder(
            entries: [.remote(modelIdentifier: Remote.model, way: .named), .method(.depth), .method(.own)],
            bounds: ["depth": 0.18, "remote:claude-sonnet-5-5:named": 0.22], setByUser: false
        )
        let made = try #require(MealDraft.afterRemote(
            input: Captures.input(.twoView), outcome: .estimate(estimate), answer: answer, record: Remote.record(), at: Estimates.at,
            database: Estimates.database
        ))
        #expect(made.corrections.count == 1 && made.held == nil)
        #expect(made.remote?.applied == .order && made.remote?.way == .named)
        let rice = MealState(estimate: made.estimate, corrections: made.corrections, database: Estimates.database).rows[0]
        #expect(rice.current.name == "White rice" && rice.setBy == .model(tag: "sonnet5.5"))
    }

    @Test("Otherwise the answer is held, and Use applies it by the user in the held way")
    func heldThenUsed() throws {
        var made = try #require(MealDraft.afterRemote(
            input: Captures.input(.twoView), outcome: .estimate(MealDrafts.estimate()), answer: answer, record: Remote.record(),
            at: Estimates.at, database: Estimates.database
        ))
        #expect(made.corrections.isEmpty)
        #expect(made.held == HeldAnswer(answer: answer, way: .named))
        #expect(made.remote?.applied == nil)
        #expect(made.estimate == MealDrafts.estimate())
        let used = made.useHeld(at: Estimates.at, database: Estimates.database)
        #expect(used != nil && made.corrections == [used] && made.held == nil)
        #expect(made.remote?.applied == .user && made.remote?.way == .named)
        let again = made.useHeld(at: Estimates.at, database: Estimates.database)
        #expect(again == nil && made.corrections.count == 1)
    }

    @Test("Without an answer the on-device estimate stands with the request's record")
    func noAnswer() throws {
        let made = try #require(MealDraft.afterRemote(
            input: Captures.input(.twoView), outcome: .estimate(MealDrafts.estimate()), answer: nil, record: Remote.record(),
            at: Estimates.at, database: Estimates.database
        ))
        #expect(made.corrections.isEmpty && made.held == nil && made.remote == Remote.record())
    }
}

@Suite("A remote answer after a refusal")
struct MadeWithoutMeasurementsTests {
    let answer = RemoteAnswer(
        foods: [
            Remote.food(1, closest: "white_rice", grams: 150, carbohydrate: 42),
            RemoteFood(number: 2, name: "Roast chicken", closest: "chicken", grams: 90, carbohydrate: 0, outline: nil),
        ],
        added: [RemoteFood(
            number: nil, name: "Peas", closest: nil, grams: 40, carbohydrate: 4,
            outline: [OutlinePoint(x: 0.1, y: 0.1), OutlinePoint(x: 0.3, y: 0.1), OutlinePoint(x: 0.2, y: 0.4)]
        )]
    )

    func partial() -> Estimate {
        var estimate = Estimates.make([(Scores.rice, nil), (Scores.chicken, nil)])
        estimate.topMask = Remote.mask()
        return estimate
    }

    @Test("The estimate keeps what the phone found, measures nothing, and the model sets every row whole")
    func estimate() throws {
        let partial = partial()
        let made = try #require(MealDraft.afterRemote(
            input: Remote.input(), outcome: .refused(.noScale, partial: partial), answer: answer, record: Remote.record(), at: Estimates.at,
            database: Estimates.database
        ))
        let estimate = made.estimate
        #expect(estimate.foods.allSatisfy { $0.origin == .remote && $0.volume == nil && $0.mass == nil && $0.composition == nil })
        #expect(estimate.foods.map(\.food) == partial.foods.map(\.food) && estimate.foods.map(\.name) == partial.foods.map(\.name))
        #expect(estimate.foods.map(\.classIndex) == [Scores.rice, Scores.chicken])
        #expect(estimate.confidence == nil && estimate.tier == nil && estimate.tierBound == nil && estimate.chosen == nil)
        #expect(estimate.degraded == .measurements)
        #expect(estimate.topMask == partial.topMask)
        #expect(made.corrections.count == 1 && made.corrections[0].author == .model(identifier: Remote.model))
        #expect(made.remote?.applied == .order && made.remote?.way == .whole)
        let state = MealState(estimate: estimate, corrections: made.corrections, database: Estimates.database)
        #expect(state.rows.map(\.current.name) == ["Basmati rice", "Roast chicken", "Peas"])
        #expect(state.rows.map(\.current.amountAtAll) == [150, 90, 40])
        #expect(state.rows.allSatisfy { $0.setBy == .model(tag: "sonnet5.5") })
        #expect(Estimates.close(state.rows[1].current.fatPerGram, 0.036))
        #expect(Estimates.close(state.totals.carbohydrate, 46))
        #expect(state.rows.map(\.number) == [1, 2, 3])
        #expect(state.rows.last?.outline == answer.added[0].outline)
    }

    @Test("Its rows offer no Keep, and the user's change counts as a correction")
    func noKeep() throws {
        let made = try #require(MealDraft.afterRemote(
            input: Remote.input(), outcome: .refused(.noScale, partial: partial()), answer: answer, record: Remote.record(), at: Estimates.at,
            database: Estimates.database
        ))
        let state = MealState(estimate: made.estimate, corrections: made.corrections, database: Estimates.database)
        #expect(state.rows.allSatisfy { $0.estimated == nil })
        #expect(!state.corrected)
        let changed = MealState(
            estimate: made.estimate, corrections: made.corrections + [Estimates.user(.amount(row: 1, grams: 120))], database: Estimates.database
        )
        #expect(changed.corrected)
    }

    @Test("With no valid answer the refusal stands")
    func noAnswer() {
        let made = MealDraft.afterRemote(
            input: Remote.input(), outcome: .refused(.noScale, partial: partial()), answer: nil, record: Remote.record(), at: Estimates.at,
            database: Estimates.database
        )
        #expect(made == nil)
    }
}
