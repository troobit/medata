import Estimation
import Foundation
import RemoteEstimation
import Testing
@testable import MedataTools

/// `medata shape-volumes`: each predicted depth image measured by the estimator's `HeightGrid`
/// with its target's food mask and resting plane (16.3, 16.4).
///
/// The scene is a box seen from straight above a plane 500 mm away: 32 by 16 pixels at a focal
/// length of 250 pixels. Its top at 437.5 mm is 56 × 28 mm, which is 28 by 14 cells, and 62.5 mm
/// high: 98 cm³. Every distance is exact in metres and in millimetres.
struct ShapeVolumesTests {
    private static let (width, height) = (160, 120)
    private let folder: TemporaryFolder
    private var predictions: URL { folder.url.appending(path: "predictions") }
    private var targets: URL { folder.url.appending(path: "targets") }

    init() throws {
        folder = try TemporaryFolder()
        for url in [predictions, targets] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    /// `box` inside the box's pixels and `rest` elsewhere, row by row.
    private static func image<Value>(box: (Int) -> Value, rest: Value) -> [Value] {
        (0..<height).flatMap { y in (0..<width).map { x in (64..<96).contains(x) && (52..<68).contains(y) ? box(x) : rest } }
    }

    private static func depth(top: Float) -> TensorFile.Tensor {
        TensorFile.Tensor("depth", shape: [height, width], float32: image(box: { _ in top }, rest: 0.5))
    }

    private static func target(
        top: Float = 0.4375, food: (Int) -> UInt8 = { _ in 0 }, readings: [UInt8]? = nil, plane: [Float] = [0, 0, -1, 0.5]
    ) -> [TensorFile.Tensor] {
        [
            depth(top: top),
            TensorFile.Tensor("readings", shape: [height, width], uint8: Data(readings ?? image(box: { _ in 1 }, rest: 1))),
            TensorFile.Tensor("food", shape: [height, width], uint8: Data(image(box: food, rest: UInt8(FoodList.background)))),
            TensorFile.Tensor("plane", shape: [4], float32: plane),
            TensorFile.Tensor("lens", shape: [4], float32: [250, 250, 80, 60]),
        ]
    }

    private func write(_ tensors: [TensorFile.Tensor], _ name: String, in directory: URL) throws {
        try TensorFile(tensors).encoded().write(to: directory.appending(path: "\(name).tensors"))
    }

    /// The JSON the command writes.
    private func result() throws -> (volumes: [NSDictionary], skipped: [String: Int]) {
        let out = folder.url.appending(path: "volumes.json")
        try ShapeVolumes.parse(["--predictions", predictions.path(), "--targets", targets.path(), "--out", out.path()]).run()
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: out)) as? [String: Any])
        return try (#require(json["volumes"] as? [NSDictionary]), #require(json["skipped"] as? [String: Int]))
    }

    private let nothingSkipped = ["no target": 0, "prediction cannot be read": 0, "target cannot be read": 0, "no food in the target": 0]

    @Test func aBoxOnAPlaneGivesTheVolumeHeightGridGives() throws {
        try write([Self.depth(top: 0.4375)], "dish_1", in: predictions)
        // The measured top is 31.25 mm high: 30 by 16 cells hold a point of it, which is 60 cm³.
        try write(Self.target(top: 0.46875), "dish_1", in: targets)
        let result = try result()
        #expect(result.volumes == [["image": "dish_1", "food": "white_rice", "volume_cm3": 98, "target_volume_cm3": 60]])
        #expect(result.skipped == nothingSkipped)

        let size = PixelSize(width: Self.width, height: Self.height)
        let lens = LensParameters(fx: 250, fy: 250, cx: 80, cy: 60, size: size)
        let mask = FoodMask(size: size, photo: size, classes: Self.image(box: { _ in 0 }, rest: UInt8(FoodList.background)))
        let direct = HeightGrid.build(
            depth: DepthImage(size: size, lens: lens, millimetres: Self.image(box: { _ in 437.5 }, rest: 500)),
            plane: Plane(normal: Vector3(0, 0, -1), offset: 500), mask: mask
        ).volumes()
        #expect(result.volumes[0]["volume_cm3"] as? Double == direct[0])
    }

    @Test func aPredictionOfAnotherSizeIsOfTheSameView() throws {
        // Every pixel at the height of the box's top, at a quarter of the target's pixels.
        try write([TensorFile.Tensor("depth", shape: [60, 80], float32: [Float](repeating: 0.4375, count: 60 * 80))], "dish_1", in: predictions)
        try write(Self.target(), "dish_1", in: targets)
        #expect(try result().volumes.map { $0["volume_cm3"] as? Double } == [98])
    }

    @Test func eachFoodOfTheMaskHasARowInTheFoodListsOrder() throws {
        // The left half is unknown food and the right half brown rice; a food at the plane has a volume of 0.
        let sunk = Self.image(box: { $0 < 80 ? 0.4375 : 0.5 }, rest: Float(0.5))
        try write([TensorFile.Tensor("depth", shape: [Self.height, Self.width], float32: sunk)], "dish_1", in: predictions)
        try write(Self.target(food: { $0 < 80 ? UInt8(FoodList.unknownFood) : 1 }), "dish_1", in: targets)
        #expect(try result().volumes == [
            ["image": "dish_1", "food": "brown_rice", "volume_cm3": 0, "target_volume_cm3": 49],
            ["image": "dish_1", "food": "unknown_food", "volume_cm3": 49, "target_volume_cm3": 49],
        ])
    }

    @Test func aTargetsPixelWithNoReadingIsNotMeasured() throws {
        // The right half of the box has no reading, whatever its depth says; the prediction keeps it.
        try write([Self.depth(top: 0.4375)], "dish_1", in: predictions)
        try write(Self.target(readings: Self.image(box: { $0 < 80 ? 1 : 0 }, rest: 1)), "dish_1", in: targets)
        #expect(try result().volumes == [["image": "dish_1", "food": "white_rice", "volume_cm3": 98, "target_volume_cm3": 49]])
    }

    @Test func whatCannotBeMeasuredIsTalliedAndTheRestGoOn() throws {
        for name in ["a", "b", "c", "d", "e", "f", "g"] { try write([Self.depth(top: 0.4375)], name, in: predictions) }
        try write(Self.target(), "b", in: targets)
        try Data("not a tensor file".utf8).write(to: predictions.appending(path: "c.tensors"))
        try write(Self.target(), "c", in: targets)
        try write([Self.depth(top: 0.4375)], "d", in: targets)
        try write(Self.target(food: { _ in UInt8(FoodList.background) }), "e", in: targets)
        // A plane that faces away from the lens, as one with its normal the wrong way round does.
        try write(Self.target(plane: [0, 0, 1, 0.5]), "f", in: targets)
        try write(Self.target(), "g", in: targets)
        try Data().write(to: predictions.appending(path: "notes.txt"))
        let result = try result()
        #expect(result.volumes.map { $0["image"] as? String } == ["b", "g"])
        #expect(result.skipped == ["no target": 1, "prediction cannot be read": 1, "target cannot be read": 2, "no food in the target": 1])
    }

    @Test func aFolderThatIsNotThereIsAnError() throws {
        let command = try ShapeVolumes.parse(["--predictions", predictions.path() + "/absent", "--targets", targets.path()])
        #expect(throws: (any Error).self) { try command.run() }
    }
}
