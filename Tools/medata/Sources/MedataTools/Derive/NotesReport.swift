import ArgumentParser
import Foundation
import GRDB
import Platform
import Records
import Training

/// `medata notes`: what was written or said on the phone and is about no attempt.
struct NotesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "notes", abstract: "Reads the notes of the corpus.", subcommands: [NotesReport.self])
}

/// `medata notes report`: the spoken requests, those that went wrong first (voice 7.3), and every note joined to no meal or attempt, by the screen it was raised
/// from (15.11). A note of an attempt is read with its capture.
struct NotesReport: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "report", abstract: "Lists the spoken requests, then the notes that are about no capture, by screen.")

    @OptionGroup var corpus: CorpusOption

    @Option(help: "The file to write, as Markdown.")
    var out: URL?

    func run() throws {
        let text = try Self.text(of: Corpus(corpus.folder))
        print(text)
        if let out { try Data("\(text)\n".utf8).write(to: out, options: .atomic) }
    }

    static func text(of corpus: Corpus) throws -> String {
        let notes = try corpus.index.read { try NoteRow.fetchAll($0, sql: "SELECT * FROM notes WHERE attempt IS NULL ORDER BY screen, created_at, id") }
        var blocks = try SpokenReport(corpus).blocks + ["# Notes about no capture"]
        var screen: String?
        for note in notes {
            if note.screen != screen { blocks.append("## \(note.screen)") }
            screen = note.screen
            blocks.append("### \(note.createdAt.formatted(.iso8601))")
            blocks.append(note.text)
            if note.screenshot != nil { blocks.append("Screenshot: \(corpus[Corpus.screenshot(note.id)].path(percentEncoded: false))") }
        }
        if notes.isEmpty { blocks.append("None.") }
        return blocks.joined(separator: "\n\n")
    }
}
