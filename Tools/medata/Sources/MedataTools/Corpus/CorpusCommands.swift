import ArgumentParser
import Foundation
import Training

/// `medata pull`: copies to the corpus what the phone recorded in developer mode.
struct PullCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pull", abstract: "Copies the notes, the database and, when asked, the bundles from the phone into the corpus."
    )

    @Flag(help: "Copy the capture bundles too.")
    var bundles = false

    @Flag(help: "Have the phone remove the bundles of which the corpus holds a whole copy.")
    var removePulled = false

    @Option(help: "The phone, as `xcrun devicectl list devices` shows it. $DEVICE sets the default, as for `make dev`.")
    var device = ProcessInfo.processInfo.environment["DEVICE"] ?? "you"

    @Option(help: "The bundle identifier of the copy of Medata to pull from.")
    var app = "rtob.MeData"

    @OptionGroup var shared: SharedOptions

    func run() throws {
        let outcome = try Pull(
            corpus: Corpus(shared.corpus), phone: Devicectl(device: device, app: app), device: device, takesBundles: bundles, removesPulled: removePulled
        ).run()
        try shared.publish(outcome.report)
        if outcome.notCopied > 0 { throw ExitCode.failure }
    }
}

/// `medata corpus`: makes the corpus, and changes what it holds of one capture.
struct CorpusCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "corpus", abstract: "Makes the corpus and changes what it holds.", subcommands: [Init.self, Remove.self, SetUse.self]
    )

    enum Skip: String, CaseIterable, Sendable {
        case notInTheCorpus = "not in the corpus"
    }

    struct Init: ParsableCommand {
        static let configuration = CommandConfiguration(commandName: "init", abstract: "Makes an empty corpus.")

        @OptionGroup var shared: SharedOptions

        func run() throws {
            try Corpus.create(at: shared.corpus)
            try shared.publish(Report(tables: [Table(title: "corpus", columns: ["folder"], rows: [[.text(shared.corpus.path(percentEncoded: false))]])]))
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "remove", abstract: "Removes captures, with their notes and everything joined to them."
        )

        @Argument(help: "The attempts to remove.")
        var attempts: [UUID]

        @OptionGroup var shared: SharedOptions

        func run() throws {
            let corpus = try Corpus(shared.corpus)
            var skipped = SkipTally<Skip>()
            let removed = try corpus.index.write { db in
                try attempts.filter { attempt in
                    let isRemoved = try corpus.remove(attempt, in: db)
                    if !isRemoved { skipped.add(.notInTheCorpus) }
                    return isRemoved
                }
            }
            try shared.publish(Report(
                tables: [Table(title: "removed", columns: ["attempt"], rows: removed.map { [.text($0.uuidString)] })], skipped: skipped
            ))
        }
    }

    struct SetUse: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "use", abstract: "Sets what captures may be used for.",
            usage: "medata corpus use <attempt> ... training|evaluation|none [--corpus <corpus>] [--out <out>]"
        )

        /// The parser takes no argument after a list, so the last word is read apart in `validate`.
        @Argument(help: ArgumentHelp("The attempts, then training, evaluation or none.", valueName: "attempt> ... <use"))
        var words: [String]

        @OptionGroup var shared: SharedOptions

        private var attempts: [UUID] { words.dropLast().compactMap(UUID.init(uuidString:)) }
        private var use: CaptureUse? { words.last.flatMap(CaptureUse.init) }

        func validate() throws {
            guard words.count > 1, use != nil || words.last == "none" else { throw ValidationError("After the attempts, give training, evaluation or none.") }
            for word in words.dropLast() where UUID(uuidString: word) == nil { throw ValidationError("\(word) is no attempt.") }
        }

        func run() throws {
            let corpus = try Corpus(shared.corpus)
            var skipped = SkipTally<Skip>()
            let changed = try corpus.index.write { db in
                try attempts.filter { attempt in
                    let isStored = try corpus.use(attempt, for: use, in: db)
                    if !isStored { skipped.add(.notInTheCorpus) }
                    return isStored
                }
            }
            try shared.publish(Report(
                tables: [Table(title: "captures", columns: ["attempt", "use"], rows: changed.map { [.text($0.uuidString), .text(use?.rawValue ?? "none")] })],
                skipped: skipped
            ))
        }
    }
}
