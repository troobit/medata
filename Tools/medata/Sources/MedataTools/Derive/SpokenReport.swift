import Foundation
import GRDB
import Platform
import Records
import Training

/// The first section of `medata notes report`: every spoken request, those the user undid or changed
/// first (voice 7.3). Each is printed as an example of `Requests.json`, with what became of it below.
struct SpokenReport {
    private enum Group: String, CaseIterable {
        case undone = "Undone", changed = "Changed", failed = "Failed", abandoned = "Abandoned", recorded = "Recorded"
    }

    private struct Entry {
        var request: SpokenRequestRecord
        /// What the pulled snapshot holds of the record; nothing where it has none.
        var now: SpokenRequestRecord.Stored?

        /// The phone notes no later edit, so the two are compared here. What was kept is to the second.
        var isChanged: Bool {
            guard let was = request.recorded, let now else { return false }
            return was.value != now.value || was.kind != now.kind || abs(was.time.timeIntervalSince(now.time)) >= 1
        }

        var group: Group {
            switch request.outcome {
            case .undone: .undone
            case .failed: .failed
            case .abandoned: .abandoned
            case .recorded: isChanged ? .changed : .recorded
            }
        }
    }

    /// As `RequestCatalogue.Example` reads it.
    private struct Example: Encodable {
        var say: String
        var expect: [String: Detail.Value]
        var asks: String?
    }

    private let entries: [Entry]

    init(_ corpus: Corpus) throws {
        let rows = try corpus.index.read { try SpokenRow.fetchAll($0, sql: "SELECT * FROM spoken ORDER BY at, id") }
        guard !rows.isEmpty else {
            entries = []
            return
        }
        var configuration = Configuration()
        configuration.readonly = true
        entries = try DatabaseQueue(path: corpus[Corpus.snapshot].path(percentEncoded: false), configuration: configuration).read { db in
            let database = try UUID.fetchOne(db, sql: "SELECT database_id FROM training_meta")
            return try rows.map { row in
                let request = try row.request()
                // Another database's readings have the same numbers.
                let record = row.databaseId == database ? request.record : nil
                return Entry(request: request, now: try record.flatMap { try Self.stored($0, in: db) })
            }
        }
    }

    private static func stored(_ record: RecordRef, in db: Database) throws -> SpokenRequestRecord.Stored? {
        let row = switch record {
        case .event(let id): try Row.fetchOne(db, sql: "SELECT value, kind, time FROM event WHERE id = ?", arguments: [id.uuidString])
        case .reading(let seq): try Row.fetchOne(db, sql: "SELECT value, kind, time FROM reading WHERE seq = ?", arguments: [seq])
        }
        return row.map { .init(value: $0["value"], kind: $0["kind"], time: Date(milliseconds: $0["time"])) }
    }

    /// The report's paragraphs.
    var blocks: [String] {
        get throws {
            guard !entries.isEmpty else { return ["# Spoken requests", "None."] }
            let groups = Dictionary(grouping: entries, by: \.group)
            return try ["# Spoken requests"] + Group.allCases.flatMap { group in
                guard let entries = groups[group] else { return [String]() }
                return try ["## \(group.rawValue)"] + entries.flatMap(Self.blocks)
            }
        }
    }

    private static func blocks(_ entry: Entry) throws -> [String] {
        let request = entry.request
        var lines = ["From: \(request.route.rawValue)"]
        if case .string(let time) = request.received["time"] { lines.append("Time said: \(time)") }
        if let matched = request.matched {
            let amount = matched.grams.map { ", \($0.formatted(number)) g" } ?? ""
            lines.append("Matched: \(matched.food)\(amount)\(matched.isStated ? "" : " (usual serving)"), \(matched.source)")
        }
        if let line = request.line { lines.append("Said back: \(line)") }
        if let recorded = request.recorded { lines.append("Recorded: \(text(recorded))") }
        if entry.isChanged, let now = entry.now { lines.append("Now: \(text(now))") }
        return [
            "### \(request.request), \(request.at.formatted(.iso8601))",
            "```json\n\(try example(request))\n```",
            lines.map { "- \($0)" }.joined(separator: "\n"),
        ]
    }

    /// Siri hands over values and not the sentence, and dictation the sentence and not its values: what is
    /// lacking is left empty, to be written in before the example joins the script.
    private static func example(_ request: SpokenRequestRecord) throws -> String {
        var values = request.received
        let text = values.removeValue(forKey: "text")
        var example = Example(say: "", expect: values, asks: request.missing)
        if case .string(let words) = text { example.say = words }
        if values["time"] != nil, let time = request.recorded?.time {
            example.expect["time"] = .string("\(Int((time.timeIntervalSince(request.at) / 60).rounded())) min")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(example), as: UTF8.self)
    }

    private static func text(_ stored: SpokenRequestRecord.Stored) -> String {
        [[stored.value?.formatted(number), stored.kind].compactMap(\.self).joined(separator: " "), stored.time.formatted(.iso8601)]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static let number = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...1)).locale(Locale(identifier: "en_IE"))
}
