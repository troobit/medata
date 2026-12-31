import ArgumentParser
import Foundation
import GRDB
import Records
import Training

/// `medata notes`: what was written on the phone and is about no attempt.
struct NotesCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "notes", abstract: "Reads the notes of the corpus.", subcommands: [NotesReport.self])
}

/// `medata notes report`: the kept spoken requests, then every note joined to no meal or attempt,
/// by the screen it was raised from (voice 7.3; training 15.11). A note of an attempt is read with its capture.
struct NotesReport: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "report", abstract: "Lists the kept spoken requests, and the notes that are about no capture, by screen.")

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
        var blocks = try SpokenReport.blocks(of: corpus) + ["# Notes about no capture"]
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

/// The report's first section: the kept spoken requests, those most worth reading first (voice 7.3).
enum SpokenReport {
    /// An entry as an example of `Requests.json` is written, to be pasted there: the sentence where
    /// it was dictated, and the values received.
    private struct Example: Encodable {
        var say: String
        var expect: [String: Detail.Value]
        var asks: String?
    }

    static func blocks(of corpus: Corpus) throws -> [String] {
        let rows = try corpus.index.read { try SpokenRow.fetchAll($0, sql: "SELECT * FROM spoken ORDER BY at, id") }
        let records = rows.compactMap { try? SpokenRequestRecord(json: Data(contentsOf: corpus[Corpus.spoken($0.id)])) }
        let now = try stored(records.compactMap(\.record), in: corpus[Corpus.snapshot])
        func isChanged(_ record: SpokenRequestRecord) -> Bool {
            guard let ref = record.record, let was = record.recorded, let now = now[ref] else { return false }
            return was.value != now.value || was.kind != now.kind || abs(was.time.timeIntervalSince(now.time)) >= 1
        }

        var blocks = ["# Spoken requests"]
        let groups: [(String, (SpokenRequestRecord) -> Bool)] = [
            ("Undone or changed", { $0.outcome == .undone || isChanged($0) }),
            ("Failed or abandoned", { $0.outcome == .failed || $0.outcome == .abandoned }),
            ("Recorded", { $0.outcome == .recorded && !isChanged($0) }),
        ]
        for (title, holds) in groups where records.contains(where: holds) {
            blocks.append("## \(title)")
            for record in records.filter(holds) {
                let outcome = isChanged(record) ? "changed" : record.outcome.rawValue
                blocks.append("### \(record.at.formatted(.iso8601)), \(record.request) by \(record.route.rawValue): \(outcome)")
                blocks.append("```json\n\(try example(record))\n```")
                blocks.append(lines(of: record, now: record.record.map { now[$0] }).joined(separator: "\n"))
            }
        }
        if records.isEmpty { blocks.append("None.") }
        return blocks
    }

    private static func example(_ record: SpokenRequestRecord) throws -> String {
        var expect = record.received
        var say = ""
        if case .string(let text) = expect.removeValue(forKey: "text") { say = text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(Example(say: say, expect: expect, asks: record.missing)), as: UTF8.self)
    }

    /// What was matched, what was recorded and said, and what the record holds in the snapshot.
    /// `now` is nil for a request with no record, and holds nil where the snapshot has not got it.
    private static func lines(of record: SpokenRequestRecord, now: SpokenRequestRecord.Stored??) -> [String] {
        var lines: [String] = []
        if let matched = record.matched {
            let amount = matched.grams.map { ", \(number($0)) g \(matched.amountSaid ? "said" : "assumed")" } ?? ""
            lines.append("Matched: \(matched.food)\(amount), \(matched.source) (\(matched.sourceKind))")
        }
        if let recorded = record.recorded { lines.append("Recorded: \(text(recorded))") }
        if let line = record.line { lines.append("Said: \(line)") }
        if let now { lines.append("Now: \(now.map(text) ?? "not in the snapshot")") }
        return lines.isEmpty ? ["Nothing was recorded."] : lines
    }

    private static func text(_ stored: SpokenRequestRecord.Stored) -> String {
        ([stored.value.map(number), stored.kind].compactMap { $0 } + [stored.time.formatted(.iso8601)]).joined(separator: ", ")
    }

    private static func number(_ value: Double) -> String {
        String(format: "%g", value)
    }

    /// Each record as the pulled snapshot holds it. Empty where there is no snapshot.
    private static func stored(_ refs: [RecordRef], in snapshot: URL) throws -> [RecordRef: SpokenRequestRecord.Stored] {
        guard snapshot.isThere, !refs.isEmpty else { return [:] }
        var configuration = Configuration()
        configuration.readonly = true
        return try DatabaseQueue(path: snapshot.path(percentEncoded: false), configuration: configuration).read { db in
            var stored: [RecordRef: SpokenRequestRecord.Stored] = [:]
            for ref in refs {
                let row =
                    switch ref {
                    case .event(let id): try Row.fetchOne(db, sql: "SELECT value, kind, time FROM event WHERE id = ?", arguments: [id.uuidString])
                    case .reading(let seq): try Row.fetchOne(db, sql: "SELECT value, kind, time FROM reading WHERE seq = ?", arguments: [seq])
                    }
                stored[ref] = row.map { .init(value: $0["value"], kind: $0["kind"], time: Date(milliseconds: $0["time"])) }
            }
            return stored
        }
    }
}
