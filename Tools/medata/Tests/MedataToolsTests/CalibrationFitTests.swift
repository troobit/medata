import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `calibration/fit.py` between the command that writes its samples and those that read its factors.
struct CalibrationFitTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    private func sample(_ food: String, _ grams: Double, _ volumes: [String: Double], split: CalibrationSplit = .fit) -> CalibrationSample {
        CalibrationSample(
            capture: UUID().uuidString, use: .training, split: split, source: "weighed", path: .oneView, food: food, grams: grams, volumes: volumes
        )
    }

    /// Fitted with the densities the build's food database was made from, so none of its foods is refused (7.8, 7.11).
    @Test func theFitsFactorsAreTakenByTheFoodDatabase() throws {
        let samples = (1...8).map { sample("white_rice", Double($0) * 20, ["depth": Double($0) * 25, "own": Double($0) * 40]) }
        try CalibrationSample.write(samples + [sample("peas", 50, [:]), sample("peas", 50, ["scaled": 9], split: .score)], in: folder.url)
        let file = folder.url.appending(path: "calibration.json")
        let densities = Datasets.tools.appending(path: "food_db/sources/densities.csv")
        let said = try PythonTool.run("calibration/fit.py", [
            "--samples", folder.url.appending(path: "calibration-samples.jsonl").path(), "--densities", densities.path(), "--out", file.path(),
        ], data: folder.url)
        #expect(said.contains(/no volume +1/), "\(said)")

        let calibration = try CalibrationFile.read(file)
        let resources = Datasets.tools.appending(path: "../Medata/Resources/FoodDatabase.json").standardized
        let database = try FoodDatabase.load(Data(contentsOf: resources))
        let listed = Set(FoodList.foods.map(\.key))
        for var food in database.foods where listed.contains(food.id) {
            let isFitted = calibration.calibrate(&food)
            #expect(isFitted, "\(food.id)")
            #expect(Set(food.calibration.keys) == ["depth", "own"])
        }
        let calibrated = try database.calibrated(by: calibration)
        #expect(calibrated.calibration == calibration.lineage && calibrated.edition != database.edition)
        let rice = try #require(calibrated.food("white_rice"))
        let (depth, own) = try (#require(rice.calibration["depth"]), #require(rice.calibration["own"]))
        #expect(depth.status == .calibrated && own.status == .calibrated)
        // 0.8 g for each cm³ by one method and 0.5 by the other, over the density, drawn a little toward 1.
        #expect(abs(depth.factor * rice.density.value - 0.8) < 0.03 && abs(own.factor * rice.density.value - 0.5) < 0.03)
    }
}
