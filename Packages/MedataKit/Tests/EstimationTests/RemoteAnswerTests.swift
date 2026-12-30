import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Estimation

/// The remote request, its answer and how an answer is applied (estimation 12, 6.4, 7.4; estimation design, Remote estimation).
struct RemoteAnswerTests {
    private static let model = "claude-sonnet-5-6"
    private let database: FoodDatabase
    private let photoSize = PixelSize(width: 64, height: 48)

    init() throws {
        database = try Fixtures.foodDatabase()
    }

    /// The top-down photo, 64 × 48 and flat grey, whose file says where it was taken.
    private func input(orientation: Estimation.Orientation = .up) throws -> CaptureInput {
        let image = try DecodedPhoto(size: photoSize, rgb: [UInt8](repeating: 90, count: photoSize.count * 3)).image()
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Maker"],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        var input = TestMeal.input()
        input.top.photo = data as Data
        input.top.size = photoSize
        input.top.displayOrientation = orientation
        return input
    }

    /// Rice in the photo's top-left quarter and `Unknown food` in its bottom-right, and milk, which has no volume.
    private func estimate(order: PathOrder = .default) -> Estimate {
        var estimate = TestMeal.estimate([
            TestMeal.food(1, "white_rice", volume: 100, in: database), TestMeal.food(2, nil, volume: 90.4, in: database),
            TestMeal.food(3, "milk", volume: nil, in: database),
        ], order: order, in: database)
        estimate.photoSize = photoSize
        let classes = (0..<photoSize.count).map { index -> UInt8 in
            let (x, y) = (index % 64, index / 64)
            return x < 24 && y < 20 ? 0 : x >= 40 && y >= 28 ? UInt8(FoodList.unknownFood) : UInt8(FoodList.background)
        }
        estimate.top = FoodMask(size: photoSize, photo: photoSize, classes: classes)
        return estimate
    }

    // MARK: the bundled list

    @Test func theBundledListHoldsBothProvidersAndOneDefault() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../Medata/Resources/remote-models.json")
        let list = try RemoteModelList(Data(contentsOf: file))
        #expect(Set(list.models.map(\.provider)) == Set(RemoteProvider.allCases))
        #expect(list.models.filter(\.isDefault).count == 1)
        #expect(Set(list.models.map(\.id)).count == list.models.count)
        #expect(list.models.allSatisfy { !$0.modelIdentifier.isEmpty && !$0.displayName.isEmpty && !$0.tag.isEmpty && $0.tag == $0.tag.lowercased() })
        #expect(list.selected(nil)?.isDefault == true)
        #expect(list.selected("not carried")?.isDefault == true)
        #expect(list.selected(list.models.last?.id) == list.models.last)
    }

    @Test(arguments: [[], [0, 1]])
    func aListThatDoesNotMarkOneDefaultIsRefused(marked: [Int]) throws {
        let models = (0..<3).map { index in
            RemoteModel(id: "\(index)", provider: .openai, modelIdentifier: "m\(index)", displayName: "M", tag: "m", isDefault: marked.contains(index))
        }
        let file = try JSONEncoder().encode(models)
        #expect(throws: RemoteModelListError.defaults(marked.count)) { try RemoteModelList(file) }
    }

    // MARK: the request

    @Test func theRequestHoldsTheVolumesThePathTheScaleAndTheFoodListAndNothingElseOfTheEstimate() throws {
        let request = try RemoteRequest(input: input(), outcome: .estimate(estimate()), scaleAtSurface: 0.7312, database: database)
        #expect(request.foods == [.init(number: 1, cubicCentimetres: 100), .init(number: 2, cubicCentimetres: 90.4)])
        #expect(request.path == .oneView)
        #expect(request.scaleAtSurface == 0.7312)
        #expect(request.wordingVersion == RemoteRequest.wording)
        // The food list ends the instructions, and no further food is in it.
        let lines = request.instructions.split(separator: "\n").suffix(FoodList.foods.count + 1)
        #expect(lines.first?.hasSuffix("Food list, as key: name:") == true)
        #expect(lines.dropFirst().map { $0.prefix { $0 != ":" } } == FoodList.foods.map { $0.key[...] })

        let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(Set(encoded.keys) == ["wordingVersion", "instructions", "image", "path", "foods", "scaleAtSurface"])
        let foods = try #require(encoded["foods"] as? [[String: Any]])
        #expect(foods.allSatisfy { Set($0.keys) == ["number", "cubicCentimetres"] })
        // The instructions name the whole list, so they are the same whatever the phone found.
        var other = estimate()
        other.foods[0] = TestMeal.food(1, "pasta", volume: 100, in: database)
        #expect(try RemoteRequest(input: input(), outcome: .estimate(other), scaleAtSurface: nil, database: database).instructions == request.instructions)
        for word in ["rice", "Unknown", "milk", " g"] { #expect(!request.message.contains(word)) }
        #expect(request.message.contains("1: 100 cm³") && request.message.contains("2: 90 cm³") && request.message.contains("0.731 mm"))
    }

    @Test func afterARefusalThereAreNoVolumesAndNoScale() throws {
        let request = try RemoteRequest(
            input: input(), outcome: .refused(.noScale, partial: estimate()), scaleAtSurface: 0.7, database: database
        )
        #expect(request.foods.isEmpty)
        #expect(request.scaleAtSurface == nil)
        #expect(!request.message.contains("mm") && !request.message.contains("cm³"))
        // Nothing is drawn on the photo.
        #expect(try PhotoDecoder.decode(request.image).rgb.allSatisfy { abs(Int($0) - 90) < 12 })
    }

    @Test func theImageIsAnUprightJPEGWithNoMetadataAndTheReviewsOutlines() throws {
        let request = try RemoteRequest(input: input(orientation: .right), outcome: .estimate(estimate()), scaleAtSurface: 1, database: database)
        #expect(request.image.prefix(2) == Data([0xFF, 0xD8]))
        let source = try #require(CGImageSourceCreateWithData(request.image as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
        #expect(properties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)

        let image = try PhotoDecoder.decode(request.image)
        #expect(image.size == PixelSize(width: 48, height: 64))
        /// How bright the brightest pixel is within two pixels of where a photo point is shown.
        func brightness(at point: PixelPoint) -> Int {
            let shown = Estimation.Orientation.right.upright(point, in: photoSize)
            var most = 0
            for y in max(0, Int(shown.y) - 2)...min(63, Int(shown.y) + 2) {
                for x in max(0, Int(shown.x) - 2)...min(47, Int(shown.x) + 2) { most = max(most, Int(image.rgb[(y * 48 + x) * 3])) }
            }
            return most
        }
        let areas = Outlines.areas(of: 0, in: estimate().top) + Outlines.areas(of: FoodList.unknownFood, in: estimate().top)
        #expect(areas.count == 2)
        for area in areas {
            #expect(brightness(at: area.badge) > 150)
            for corner in area.path { #expect(brightness(at: corner) > 110) }
        }
        // Away from both foods the photo is as it was.
        #expect(brightness(at: PixelPoint(x: 55, y: 8)) < 105)
    }

    @Test func aLargePhotoIsScaledAndSoIsItsScale() throws {
        let size = PixelSize(width: 1960, height: 980)
        var input = try input()
        input.top.photo = try PhotoEncoder.heic(DecodedPhoto(size: size, rgb: [UInt8](repeating: 90, count: size.count * 3)).image())
        input.top.size = size
        var estimate = estimate()
        estimate.photoSize = size
        let request = try RemoteRequest(input: input, outcome: .estimate(estimate), scaleAtSurface: 0.4, database: database)
        #expect(try PhotoDecoder.decode(request.image).size == PixelSize(width: 1568, height: 784))
        #expect(abs((request.scaleAtSurface ?? 0) - 0.5) < 1e-9)
    }

    @Test(arguments: Estimation.Orientation.allCases)
    func aTurnAndItsReverseGiveThePointBack(orientation: Estimation.Orientation) {
        let point = PixelPoint(x: 5, y: 11)
        #expect(orientation.photo(orientation.upright(point, in: photoSize), in: photoSize) == point)
        let corner = orientation.upright(PixelPoint(x: 64, y: 48), in: photoSize)
        let upright = orientation.uprightSize(of: photoSize)
        #expect((0...Double(upright.width)).contains(corner.x) && (0...Double(upright.height)).contains(corner.y))
    }

    // MARK: validation

    @Test func theSmallestValidAnswerIsTaken() throws {
        let answer = try RemoteAnswer.validate(#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":0,"carbohydrate":0}]}"#, numbers: [1])
        #expect(answer == RemoteAnswer(foods: [RemoteFood(number: 1, name: "Rice", closest: nil, grams: 0, carbohydrate: 0)]))
        let added = """
        {"foods":[],"added":[{"name":"Dal","closest":"lentils","grams":9999,"carbohydrate":9999,"outline":[{"x":0,"y":0},{"x":1,"y":0},{"x":1,"y":1}]}]}
        """
        #expect(try RemoteAnswer.validate(added, numbers: []).added.first?.outline?.count == 3)
    }

    @Test(arguments: [
        ("not json", RemoteAnswer.Invalid.unparsable),
        (#"{"added":[]}"#, .unparsable),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":"ten","carbohydrate":0}]}"#, .unparsable),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":1e999,"carbohydrate":0}]}"#, .unparsable),
        (#"{"foods":[{"number":2,"name":"Rice","closest":null,"grams":1,"carbohydrate":0}]}"#, .number),
        (#"{"foods":[{"name":"Rice","closest":null,"grams":1,"carbohydrate":0}]}"#, .number),
        (#"{"foods":[],"added":[{"name":"Rice","closest":null,"grams":1,"carbohydrate":0,"outline":[{"x":0,"y":0},{"x":1,"y":0},{"x":1,"y":1}]}]}"#, .number),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":1,"carbohydrate":0},{"number":1,"name":"Rice","closest":null,"grams":1,"carbohydrate":0}]}"#, .number),
        (#"{"foods":[{"number":1,"name":" ","closest":null,"grams":1,"carbohydrate":0}]}"#, .name),
        (#"{"foods":[{"number":1,"name":"Rice","closest":"paella","grams":1,"carbohydrate":0}]}"#, .closest),
        (#"{"foods":[{"number":1,"name":"Naan","closest":"cofid_11_973","grams":1,"carbohydrate":0}]}"#, .closest),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":-1,"carbohydrate":0}]}"#, .amount),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":1,"carbohydrate":-1}]}"#, .amount),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":10000,"carbohydrate":0}]}"#, .amount),
        (#"{"foods":[{"number":1,"name":"Rice","closest":null,"grams":10,"carbohydrate":10.1}]}"#, .amount),
    ])
    func anAnswerThatBreaksARuleIsInvalid(text: String, reason: RemoteAnswer.Invalid) {
        #expect(throws: reason) { try RemoteAnswer.validate(text, numbers: [1]) }
    }

    @Test func anAmountThatIsNotFiniteIsInvalid() {
        for value in [Double.nan, .infinity] {
            let answer = RemoteAnswer(foods: [RemoteFood(number: 1, name: "Rice", closest: nil, grams: value, carbohydrate: 0)])
            #expect(throws: RemoteAnswer.Invalid.amount) { try answer.check(numbers: [1]) }
        }
    }

    @Test(arguments: ["", #","outline":[{"x":0,"y":0},{"x":1,"y":0}]"#, #","outline":[{"x":0,"y":0},{"x":1.01,"y":0},{"x":1,"y":1}]"#, #","outline":[{"x":0,"y":0},{"x":1,"y":-0.1},{"x":1,"y":1}]"#])
    func anAddedFoodNeedsAnOutlineOnThePhoto(outline: String) {
        #expect(throws: RemoteAnswer.Invalid.outline) {
            try RemoteAnswer.validate(#"{"foods":[],"added":[{"name":"Rice","closest":null,"grams":1,"carbohydrate":0\#(outline)}]}"#, numbers: [])
        }
    }

    @Test func anAnswerWithNoFoodIsInvalid() {
        #expect(throws: RemoteAnswer.Invalid.empty) { try RemoteAnswer.validate(#"{"foods":[],"added":[]}"#, numbers: []) }
    }

    @Test func theSchemaIsJSONAndNamesTheAnswersFields() throws {
        let schema = try #require(JSONSerialization.jsonObject(with: Data(RemoteAnswer.schema.utf8)) as? [String: Any])
        #expect(schema["required"] as? [String] == ["foods", "added"])
    }

    // MARK: whether and how it is applied

    private func order(_ entries: OrderEntry..., bounds: [String: Double] = [:]) -> PathOrder {
        PathOrder(entries: entries, bounds: bounds)
    }

    @Test func anAnswerIsAppliedOnlyWithAnEntryOfItsModelAboveTheChosenMethod() {
        let (named, whole) = (OrderEntry.remote(Self.model, way: .named), OrderEntry.remote(Self.model, way: .whole))
        func decide(_ order: PathOrder) -> RemoteWay? { RemoteApplication.decide(order: order, chosen: .depth, model: Self.model) }
        #expect(decide(order(named, .method(.depth))) == .named)
        #expect(decide(order(.method(.fused), whole, named, .method(.depth))) == .whole)
        #expect(decide(order(.method(.depth), named, whole)) == nil)
        #expect(decide(order(.remote("another", way: .whole), .method(.depth), named)) == nil)
        #expect(decide(.default) == nil)
    }

    @Test func useTakesTheModelsHighestEntryAnywhereOrWhole() {
        func way(_ order: PathOrder) -> RemoteWay { RemoteApplication.wayWhenUsed(order: order, model: Self.model) }
        #expect(way(order(.method(.depth), .remote("another", way: .whole), .remote(Self.model, way: .named), .remote(Self.model, way: .whole))) == .named)
        #expect(way(.default) == .whole)
    }

    // MARK: the draft

    private var record: RemoteRecord {
        var record = TestMeal.remoteRecord(applied: nil)
        (record.modelIdentifier, record.tag) = (Self.model, "sonnet5.6")
        return record
    }

    private let answer = RemoteAnswer(
        foods: [
            RemoteFood(number: 1, name: "Basmati rice", closest: "white_rice", grams: 80, carbohydrate: 24),
            RemoteFood(number: 2, name: "Dal", closest: "lentils", grams: 90, carbohydrate: 16),
        ],
        added: [RemoteFood(number: nil, name: "Naan", closest: nil, grams: 50, carbohydrate: 25, outline: [
            PixelPoint(x: 0.1, y: 0.2), PixelPoint(x: 0.3, y: 0.2), PixelPoint(x: 0.3, y: 0.4),
        ])]
    )

    @Test func applyingAppendsOneCorrectionByTheModelAndLeavesTheMeasurementAlone() throws {
        let order = order(.remote(Self.model, way: .whole), .method(.depth), bounds: ["remote:\(Self.model):whole": 0.25])
        let estimate = estimate(order: order)
        var draft = MealDraft(estimate: estimate, input: try input(), remote: record, heldAnswer: answer)
        draft.apply(answer, way: .whole, by: .order, database: database)
        #expect(draft.corrections.map(\.author) == [.model(identifier: Self.model)])
        #expect(draft.remote?.applied == .order)
        #expect(draft.remote?.way == .whole)
        #expect(draft.heldAnswer == nil)
        // 65 g at ±25 % is 16.25 g.
        #expect(draft.estimate.tier == .moderate)
        #expect(draft.estimate.tierBound == 0.25)
        var untouched = draft.estimate
        (untouched.tier, untouched.tierBound) = (estimate.tier, estimate.tierBound)
        #expect(untouched == estimate)

        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: database)
        #expect(state.rows.map(\.name) == ["Basmati rice", "Dal", "Milk", "Naan"])
        #expect(state.totals.carbohydrate == 65)
        #expect(Signals.of(state).contains(.unknownRegion) == false)
    }

    @Test func withNoBoundForTheEntryThereIsNoTier() throws {
        var draft = MealDraft(estimate: estimate(), input: try input(), remote: record, heldAnswer: answer)
        draft.useHeldAnswer(database: database)
        #expect(draft.remote?.applied == .user)
        #expect(draft.remote?.way == .whole)
        #expect(draft.estimate.tier == nil)
        #expect(draft.estimate.tierBound == nil)
        #expect(draft.estimate.confidence == estimate().confidence)
        // It is applied once.
        draft.useHeldAnswer(database: database)
        #expect(draft.corrections.count == 1)
    }

    @Test func appliedByNameEachFoodTakesTheClosestFromItsMeasuredVolumeAndNoRowIsAdded() throws {
        let order = order(.method(.depth), .remote(Self.model, way: .named))
        var draft = MealDraft(estimate: estimate(order: order), input: try input(), remote: record, heldAnswer: answer)
        draft.useHeldAnswer(database: database)
        #expect(draft.remote?.way == .named)
        let state = MealState(estimate: draft.estimate, corrections: draft.corrections, database: database)
        #expect(state.rows.map(\.name) == ["White rice", "Lentils", "Milk"])
        let lentils = try #require(database.food("lentils"))
        #expect(state.rows[1].current.amountAtAll == 90.4 * lentils.density.value)
    }

    @Test func aValidAnswerAfterARefusalIsTheMeal() throws {
        var partial = estimate(order: order(.method(.depth), bounds: ["remote:\(Self.model):whole": 0.25]))
        partial.chosenMethod = nil
        var second = answer.added[0]
        (second.name, second.closest) = ("Chicken", "chicken")
        let draft = MealDraft(
            partial: partial, input: try input(), answer: RemoteAnswer(foods: [], added: [answer.added[0], second]), remote: record, database: database
        )
        let estimate = draft.estimate
        #expect(estimate.foods.map(\.origin) == [.remote, .remote])
        #expect(estimate.foods.map(\.number) == [1, 2])
        #expect(estimate.foods.allSatisfy { $0.volume == nil && $0.methods.isEmpty && $0.composition == nil })
        #expect(estimate.confidence == nil)
        #expect(estimate.factors.isEmpty)
        #expect(estimate.degraded == .measurements)
        #expect(estimate.totals.carbohydrate == 50)
        #expect(draft.remote?.applied == .order)
        #expect(draft.remote?.way == .whole)

        let state = MealState(estimate: estimate, corrections: draft.corrections, database: database)
        #expect(state.rows.map(\.name) == ["Naan", "Chicken"])
        // Nothing to go back to, so no `Keep`.
        #expect(state.rows.allSatisfy { $0.estimated == nil })
        #expect(state.shown.map { state.caption(of: $0).tag } == ["sonnet5.6", "sonnet5.6"])
        #expect(state.rows.allSatisfy { !$0.added && $0.outline?.count == 3 })
        #expect(state.corrected == false)
        #expect(state.totals.carbohydrate == 50)
        #expect(Signals.of(state) == [.withoutMeasurements])
    }

    @Test func aMealMadeWithoutMeasurementsHasNoTierEvenWhereItsEntryHasABound() throws {
        var partial = estimate(order: order(bounds: ["remote:\(Self.model):whole": 0.1]))
        partial.chosenMethod = nil
        let draft = MealDraft(
            partial: partial, input: try input(), answer: RemoteAnswer(foods: [], added: answer.added), remote: record, database: database
        )
        #expect(draft.estimate.tier == nil)
        #expect(draft.estimate.tierBound == nil)
    }
}
