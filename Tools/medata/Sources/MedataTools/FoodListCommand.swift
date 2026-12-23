import ArgumentParser
import Estimation
import Foundation

/// `medata food-list`: the estimator's food list, which every Python tool reads from
/// `Tools/food_list.json` (4.3).
struct FoodListCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "food-list", abstract: "Writes the estimator's food list.")

    /// The file: the list's version, and the name of each of the segmenter's output channels in order.
    private struct File: Encodable {
        var version = FoodList.version
        var channels = FoodList.channelNames
    }

    static var report: Report {
        Report(tables: [
            Table(
                title: "food list \(FoodList.version)", columns: ["channel", "name"],
                rows: FoodList.channelNames.enumerated().map { [.integer($0), .text($1)] }
            ),
        ])
    }

    @OptionGroup var shared: SharedOptions

    func run() throws {
        print(Self.report.text)
        try shared.write(JSONEncoder.file.encode(File()) + Data("\n".utf8))
    }
}
