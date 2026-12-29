import ArgumentParser
import Foundation

/// `medata`: everything on the Mac that runs the estimator or reads a capture (training design,
/// The `medata` tool). A command is a type here; each one prints a `Report`.
public struct Medata: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "medata", abstract: "Runs Medata's estimator and reads its captures on the Mac.",
        subcommands: [
            PullCommand.self, CorpusCommand.self, ReplayCommand.self, ParityCommand.self, BenchmarkCommand.self, CompareCommand.self,
            RemoteScoreCommand.self, OutsideCheckCommand.self, ScaleThresholdCommand.self, FoodDatabaseCommand.self, FoodListCommand.self, ShapeVolumes.self,
            DeriveCommand.self, DatasetSamplesCommand.self, NotesCommand.self, OrderCommand.self, PhoneRunCommand.self,
        ]
    )

    public init() {}
}

/// The options every command takes.
struct SharedOptions: ParsableArguments {
    @Option(help: "The corpus of captures. $MEDATA_CORPUS sets the default.")
    var corpus: URL = defaultCorpus(in: ProcessInfo.processInfo.environment)

    @Option(help: "The file to write, as JSON.")
    var out: URL?

    static func defaultCorpus(in environment: [String: String]) -> URL {
        environment["MEDATA_CORPUS"].map { URL(filePath: $0) } ?? .homeDirectory.appending(path: "repos/medata-corpus")
    }

    /// Prints a report, and writes it where `--out` says.
    func publish(_ report: Report) throws {
        print(report.text)
        try write(report.json())
    }

    /// Writes a file of a command's own where `--out` says.
    func write(_ file: Data) throws {
        if let out { try file.write(to: out, options: .atomic) }
    }
}

/// An attempt named on the command line.
extension UUID: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        self.init(uuidString: argument)
    }
}

/// A file or folder named on the command line.
extension URL: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        self.init(filePath: argument)
    }

    public var defaultValueDescription: String { path(percentEncoded: false) }
}
