import Estimation
import Foundation
import RemoteEstimation
import Testing
@testable import MedataTools

/// `medata shape-volumes`: each predicted depth image measured by the estimator's own code, from
/// the resting surface as that image shows it, at the pixels the target gives for it (16.3, 16.4).
///
/// The scene is a box seen from straight above a plane 500 mm away: 32 by 16 pixels at a focal
/// length of 250 pixels. Its top at 437.5 mm is 56 × 28 mm, which is 28 by 14 cells, and 62.5 mm
/// high: 98 cm³. Every distance is exact in metres and in millimetres.
struct ShapeVolumesTests {
    private static let (width, height) = (160, 120)
    private let folder: TemporaryFolder
    private var predictions: URL { folder.url.appending(path: "predictions") }
    private var targets: URL { folder.url.appending(path: "targets") }
    private var checkpoint: URL { folder.url.appending(path: "checkpoint") }

    init() throws {
        folder = try TemporaryFolder()
        for url in [predictions, targets, checkpoint] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    /// `box` inside the box's pixels and `rest` elsewhere, row by row.
    private static func image<Value>(box: (Int) -> Value, rest: Value) -> [Value] {
        (0..<height).flatMap { y in (0..<width).map { x in (64..<96).contains(x) && (52..<68).contains(y) ? box(x) : rest } }
    }

    private static func depth(_ metres: [Float], width: Int = width, height: Int = height) -> TensorFile.Tensor {
        TensorFile.Tensor("depth", shape: [height, width], float32: metres)
    }

    private static func depth(top: Float, plane: Float = 0.5) -> TensorFile.Tensor {
        depth(image(box: { _ in top }, rest: plane))
    }

    private static func target(top: Float = 0.4375, food: (Int) -> UInt8 = { _ in 0 }, readings: [UInt8]? = nil) -> [TensorFile.Tensor] {
        [
            depth(top: top),
            TensorFile.Tensor("readings", shape: [height, width], uint8: Data(readings ?? image(box: { _ in 1 }, rest: 1))),
            TensorFile.Tensor("food", shape: [height, width], uint8: Data(image(box: food, rest: UInt8(FoodList.background)))),
            TensorFile.Tensor("plane", shape: [4], float32: [0, 0, -1, 0.5]),
            TensorFile.Tensor("lens", shape: [4], float32: [250, 250, 80, 60]),
        ]
    }

    private func write(_ tensors: [TensorFile.Tensor], _ name: String, in directory: URL) throws {
        try TensorFile(tensors).encoded().write(to: directory.appending(path: "\(name).tensors"))
    }

    private struct Row {
        var image: String
        var food: String
        var volume: Double
        var trueScale: Double
        var target: Double
    }

    /// The JSON the command writes.
    private func result(withCheckpoint: Bool = false) throws -> (volumes: [Row], agreement: [NSDictionary]?, skipped: [String: Int]) {
        let out = folder.url.appending(path: "volumes.json")
        try ShapeVolumes.parse(
            ["--predictions", predictions.path(), "--targets", targets.path(), "--out", out.path()]
                + (withCheckpoint ? ["--checkpoint", checkpoint.path()] : [])
        ).run()
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        let rows = try #require(json["volumes"] as? [[String: Any]]).map { row in
            try Row(
                image: #require(row["image"] as? String), food: #require(row["food"] as? String), volume: #require(row["volume_cm3"] as? Double),
                trueScale: #require(row["true_scale_volume_cm3"] as? Double), target: #require(row["target_volume_cm3"] as? Double)
            )
        }
        return try (rows, json["agreement"] as? [NSDictionary], #require(json["skipped"] as? [String: Int]))
    }

    private let nothingSkipped = [
        "no target": 0, "prediction cannot be read": 0, "target cannot be read": 0, "no food in the target": 0,
        "no resting surface in the target": 0, "no food or resting surface in the prediction": 0, "checkpoint's image cannot be measured": 0,
    ]

    private func isClose(_ volume: Double, _ expected: Double, within tolerance: Double = 1e-6) -> Bool {
        abs(volume - expected) <= tolerance
    }

    @Test func aBoxOnAPlaneGivesTheVolumeTheEstimatorGives() throws {
        try write([Self.depth(top: 0.4375)], "dish_1", in: predictions)
        // The measured top is 31.25 mm high: 30 by 16 cells hold a point of it, which is 60 cm³.
        try write(Self.target(top: 0.46875), "dish_1", in: targets)
        let result = try result()
        let row = try #require(result.volumes.first)
        #expect(result.volumes.count == 1 && row.image == "dish_1" && row.food == "white_rice")
        #expect(isClose(row.volume, 98) && isClose(row.target, 60))
        #expect(result.agreement == nil)
        #expect(result.skipped == nothingSkipped)

        // The same by the estimator: the surface found in the measured depth, then the methods `own` and `scaled`.
        let size = PixelSize(width: Self.width, height: Self.height)
        let lens = LensParameters(fx: 250, fy: 250, cx: 80, cy: 60, size: size)
        let mask = FoodMask(size: size, photo: size, classes: Self.image(box: { _ in 0 }, rest: UInt8(FoodList.background)))
        let measured = DepthMap(size: size, lens: lens, millimetres: Self.image(box: { _ in 468.75 }, rest: 500), confidence: Self.image(box: { _ in 2 }, rest: 2))
        let predicted = DepthImage(size: size, lens: lens, millimetres: Self.image(box: { _ in 437.5 }, rest: 500))
        let plane = try #require(RestingSurface.find(mask: mask, lens: lens, in: .depth(measured))?.plane(through: predicted))
        let factor = 468.75 / 437.5
        #expect(row.volume == HeightGrid.build(depth: predicted, plane: plane, mask: mask).volumes()[0])
        #expect(row.trueScale == HeightGrid.build(depth: predicted, scale: factor, plane: plane.scaled(by: factor), mask: mask).volumes()[0])
    }

    /// A box 25 mm high on a plane 350 mm away, large enough that the cells at its edge are few.
    @Test(arguments: [0.9, 0.99, 1.01, 1.1])
    func anErrorOfScaleChangesTheVolumeByItsCube(factor: Double) throws {
        let (width, height) = (200, 168)
        func image<Value>(box: Value, rest: Value) -> [Value] {
            (0..<height).flatMap { y in (0..<width).map { x in (23..<177).contains(x) && (22..<146).contains(y) ? box : rest } }
        }
        func depth(times factor: Double) -> TensorFile.Tensor {
            Self.depth(image(box: Float(0.325 * factor), rest: Float(0.35 * factor)), width: width, height: height)
        }
        try write([depth(times: factor)], "dish_1", in: predictions)
        try write([
            depth(times: 1),
            TensorFile.Tensor("readings", shape: [height, width], uint8: Data(image(box: 1, rest: 1))),
            TensorFile.Tensor("food", shape: [height, width], uint8: Data(image(box: 0, rest: UInt8(FoodList.background)))),
            TensorFile.Tensor("plane", shape: [4], float32: [0, 0, -1, 0.35]),
            TensorFile.Tensor("lens", shape: [4], float32: [250, 250, 100, 84]),
        ], "dish_1", in: targets)
        let row = try #require(try result().volumes.first)
        // A cell the box's edge crosses counts whole, so each side may be up to a cell longer at either end.
        let sides = [154, 124].map { Double($0) * 325 / 250 * min(factor, 1) }
        let tolerance = sides.reduce(1) { $0 * ($1 + 2 * HeightGrid.cellSize) / $1 } - 1
        #expect(tolerance < 0.06)
        #expect(isClose(row.volume / row.target, factor * factor * factor, within: tolerance * factor * factor * factor))
        #expect(isClose(row.trueScale / row.target, 1, within: 0.01))
    }

    @Test func aPredictionIsMeasuredFromThePlaneItShows() throws {
        // Everything 20 mm nearer than the target has it: the box is as high as it was, and its pixels, now 1.67 mm
        // apart, reach 25.9 and 12.5 mm from its centre: 26 by 14 cells.
        try write([Self.depth(top: 0.4175, plane: 0.48)], "dish_1", in: predictions)
        try write(Self.target(), "dish_1", in: targets)
        #expect(isClose(try #require(try result().volumes.first).volume, 91, within: 1e-3))
    }

    @Test func aPredictionOfAnotherSizeIsOfTheSameView() throws {
        // A quarter of the target's pixels, each the mean of four alike.
        let quarter: [Float] = (0..<60).flatMap { y in (0..<80).map { x in (32..<48).contains(x) && (26..<34).contains(y) ? 0.4375 : 0.5 } }
        try write([Self.depth(quarter, width: 80, height: 60)], "dish_1", in: predictions)
        try write(Self.target(), "dish_1", in: targets)
        // Between two of its pixels the depth is read between their values, so the box's edge slopes.
        #expect(isClose(try #require(try result().volumes.first).volume, 98, within: 10))
    }

    @Test func eachFoodOfTheMaskHasARowInTheFoodListsOrder() throws {
        // The left half is unknown food and the right half brown rice; a food at the plane has a volume of 0.
        let sunk = Self.image(box: { $0 < 80 ? 0.4375 : 0.5 }, rest: Float(0.5))
        try write([Self.depth(sunk)], "dish_1", in: predictions)
        try write(Self.target(food: { $0 < 80 ? UInt8(FoodList.unknownFood) : 1 }), "dish_1", in: targets)
        let rows = try result().volumes
        #expect(rows.map(\.food) == ["brown_rice", "unknown_food"])
        #expect(isClose(rows[0].volume, 0) && isClose(rows[0].target, 49))
        #expect(isClose(rows[1].volume, 49) && isClose(rows[1].target, 49))
    }

    @Test func aTargetsPixelWithNoReadingIsNotMeasured() throws {
        // The right half of the box has no reading, whatever its depth says; the prediction keeps it.
        try write([Self.depth(top: 0.4375)], "dish_1", in: predictions)
        try write(Self.target(readings: Self.image(box: { $0 < 80 ? 1 : 0 }, rest: 1)), "dish_1", in: targets)
        let row = try #require(try result().volumes.first)
        #expect(isClose(row.volume, 98) && isClose(row.target, 49))
    }

    @Test func whatCannotBeMeasuredIsTalliedAndTheRestGoOn() throws {
        for name in ["a", "b", "c", "d", "e", "f", "g", "h"] { try write([Self.depth(top: 0.4375)], name, in: predictions) }
        try write(Self.target(), "b", in: targets)
        try Data("not a tensor file".utf8).write(to: predictions.appending(path: "c.tensors"))
        try write(Self.target(), "c", in: targets)
        try write([Self.depth(top: 0.4375)], "d", in: targets)
        try write(Self.target(food: { _ in UInt8(FoodList.background) }), "e", in: targets)
        // Nothing round the food was measured.
        try write(Self.target(readings: Self.image(box: { _ in 1 }, rest: 0)), "f", in: targets)
        // The prediction has a distance at the food alone.
        try write([Self.depth(top: 0.4375, plane: 0)], "g", in: predictions)
        try write(Self.target(), "g", in: targets)
        try write(Self.target(), "h", in: targets)
        try Data().write(to: predictions.appending(path: "notes.txt"))
        let result = try result()
        #expect(result.volumes.map(\.image) == ["b", "h"])
        #expect(result.skipped == [
            "no target": 1, "prediction cannot be read": 1, "target cannot be read": 1, "no food in the target": 1,
            "no resting surface in the target": 1, "no food or resting surface in the prediction": 1, "checkpoint's image cannot be measured": 0,
        ])
    }

    @Test func aFolderThatIsNotThereIsAnError() throws {
        let command = try ShapeVolumes.parse(["--predictions", predictions.path() + "/absent", "--targets", targets.path()])
        #expect(throws: (any Error).self) { try command.run() }
    }

    // MARK: The export check (16.3)

    @Test(arguments: [
        (100, 100, true), (102, 100, true), (98, 100, true), (102.1, 100, false), (97.9, 100, false),
        // The app shows a volume to the nearest cm³, and 0 agrees with nothing.
        (0, 0, false), (0.4, 0.4, false), (0, 100, false), (100, 0, false), (1, 1, true),
    ])
    func volumesAgreeWithinTwoPerCentWhereThereIsFood(volume: Double, checkpoint: Double, agrees: Bool) {
        #expect(ShapeVolumes.agrees(volume, withCheckpoint: checkpoint) == agrees)
    }

    @Test func aPackageIsComparedWithItsCheckpointImageByImage() throws {
        // `flat` shows no food in either: both volumes are 0.
        for (name, package, checkpointTop) in [("far", 0.4375, 0.4475), ("flat", 0.5, 0.5), ("same", 0.4375, 0.4375)] as [(String, Float, Float)] {
            try write([Self.depth(top: package)], name, in: predictions)
            try write([Self.depth(top: checkpointTop)], name, in: checkpoint)
            // Two foods, so that an image's volume is the sum of its foods'.
            try write(Self.target(food: { $0 < 80 ? 0 : 1 }), name, in: targets)
        }
        try write([Self.depth(top: 0.4375)], "unpaired", in: predictions)
        try write(Self.target(), "unpaired", in: targets)
        let result = try result(withCheckpoint: true)
        let agreement = try #require(result.agreement)
        #expect(agreement.map { $0["image"] as? String } == ["far", "flat", "same"])
        #expect(agreement.map { $0["agrees"] as? String } == ["no", "no", "yes"])
        #expect(isClose(try #require(agreement[2]["volume_cm3"] as? Double), 98))
        #expect(isClose(try #require(agreement[2]["checkpoint_volume_cm3"] as? Double), 98))
        #expect(result.skipped["checkpoint's image cannot be measured"] == 1)
    }
}
