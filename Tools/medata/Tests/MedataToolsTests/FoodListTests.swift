import Estimation
import Foundation
import Testing
@testable import MedataTools

/// `medata food-list`: the food list as the Python tools read it (4.3).
struct FoodListTests {
    /// `Tools/` in the checkout the tests are built from.
    private let tools = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../..").standardized

    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    private func written() throws -> Data {
        let file = folder.url.appending(path: "food_list.json")
        try FoodListCommand.parse(["--out", file.path()]).run()
        return try Data(contentsOf: file)
    }

    @Test func theFileHoldsTheVersionAndTheChannelNamesInOrder() throws {
        let json = try #require(JSONSerialization.jsonObject(with: written()) as? [String: Any])
        #expect(Set(json.keys) == ["version", "channels"])
        #expect(json["version"] as? String == FoodList.version)
        #expect(json["channels"] as? [String] == FoodList.channelNames)
        #expect(FoodList.channelNames.count == FoodList.classCount)
    }

    @Test func thePrintedTableHoldsWhatTheFileDoes() {
        let lines = FoodListCommand.report.text.split(separator: "\n")
        #expect(lines[0] == "food list \(FoodList.version)")
        #expect(lines.dropFirst(2).map { $0.split(separator: " ").map(String.init) } == FoodList.channelNames.enumerated().map { ["\($0)", $1] })
    }

    /// After a change to the list: `swift run --package-path Tools/medata medata food-list --out Tools/food_list.json`.
    @Test func theCommittedFileIsTheOneTheCommandWrites() throws {
        let committed = try Data(contentsOf: tools.appending(path: "food_list.json"))
        #expect(try committed == written(), "Tools/food_list.json is not the estimator's food list")
    }
}
