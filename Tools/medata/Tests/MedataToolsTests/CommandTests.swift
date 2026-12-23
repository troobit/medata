import ArgumentParser
import Foundation
import Testing
import Training
@testable import MedataTools

/// What every command shares: its options, its table, its skip tally and the JSON form of them.
struct CommandTests {
    /// Every command that does something, by its path from the root.
    private static func leaves(of command: any ParsableCommand.Type = Medata.self) -> [any ParsableCommand.Type] {
        let subcommands = command.configuration.subcommands
        return subcommands.isEmpty ? [command] : subcommands.flatMap { leaves(of: $0) }
    }

    @Test func everyCommandTakesACorpusAndAnOutputFile() {
        #expect(!Self.leaves().isEmpty)
        for command in Self.leaves() {
            let help = command.helpMessage()
            #expect(help.contains("--corpus <"), "\(command)")
            #expect(help.contains("--out <"), "\(command)")
        }
    }

    @Test func theCorpusIsTheOptionThenTheEnvironmentThenTheHomeFolder() throws {
        let options = try SharedOptions.parse(["--corpus", "/some/corpus", "--out", "/some/file.json"])
        #expect(options.corpus.path() == "/some/corpus")
        #expect(options.out?.path() == "/some/file.json")
        #expect(SharedOptions.defaultCorpus(in: ["MEDATA_CORPUS": "/another/corpus"]).path() == "/another/corpus")
        #expect(SharedOptions.defaultCorpus(in: [:]).path() == NSHomeDirectory() + "/repos/medata-corpus")
    }

    private enum Reason: String, CaseIterable {
        case noTarget = "no target"
        case unreadable
    }

    private func report() -> Report {
        var skips = SkipTally<Reason>()
        skips.add(.noTarget)
        skips.add(.noTarget)
        return Report(
            tables: [
                Table(title: "volumes", columns: ["image", "volume_cm3"], rows: [["dish_1", 12.5], ["a longer name", 0.0004]]),
                Table(title: "counts", columns: ["n"], rows: [[3]]),
            ],
            skipped: skips
        )
    }

    @Test func theTablesAndEverySkipReasonArePrinted() {
        #expect(report().text == """
            volumes
            image          volume_cm3
            dish_1         12.5
            a longer name  0.0004

            counts
            n
            3

            skipped
            no target   2
            unreadable  0
            """)
    }

    @Test func theJSONHoldsWhatIsPrinted() throws {
        let json = try #require(JSONSerialization.jsonObject(with: report().json()) as? [String: Any])
        #expect(Set(json.keys) == ["volumes", "counts", "skipped"])
        #expect(json["volumes"] as? [NSDictionary] == [["image": "dish_1", "volume_cm3": 12.5], ["image": "a longer name", "volume_cm3": 0.0004]])
        #expect(json["counts"] as? [NSDictionary] == [["n": 3]])
        #expect(json["skipped"] as? NSDictionary == ["no target": 2, "unreadable": 0])
    }

    @Test func aReportWithNothingToSkipHasNoTally() throws {
        let report = Report(tables: [Table(title: "counts", columns: ["n"], rows: [[3]])])
        #expect(report.text == "counts\nn\n3")
        let json = try #require(JSONSerialization.jsonObject(with: report.json()) as? [String: Any])
        #expect(Set(json.keys) == ["counts"])
    }
}
