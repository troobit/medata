import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

extension TestCorpus {
    /// Adds a capture as a pull leaves it: the phone's log entry, the meal's weighed record and
    /// corrections, and its bundle unless `hasBundle` is false.
    func add(
        _ record: AttemptRecord, weighed: WeighedRecord?, corrections: [Correction] = [], use: CaptureUse? = nil, stated: Int? = nil, hasBundle: Bool = true
    ) throws {
        let id = record.input.attempt
        let entry = EstimationLogEntry(attempt: record, remote: nil, bundle: .written)
        if hasBundle { try CaptureBundle.write(record, to: corpus[Corpus.bundle(id)]) }
        var row = CaptureRow(attempt: id, pull: UUID(), databaseId: nil)
        row.take(Snapshot.LogRow(attempt: id, time: entry.time, result: entry.result, path: entry.path, text: "", entry: entry))
        if let weighed { row.take(weighed) }
        (row.use, row.hasBundle) = (use, hasBundle)
        try corpus.index.write { db in
            try row.insert(db)
            func put(_ value: some Encodable, _ table: String, _ column: String = "record") throws {
                try db.execute(sql: "INSERT INTO \(table) (attempt, \(column)) VALUES (?, ?)", arguments: [id.uuidString, MedataTools.json(value)])
            }
            try put(entry, "log_entries", "entry")
            if let weighed { try put(weighed, "weighed") }
            if !corrections.isEmpty { try put(corrections, "corrections") }
            if let stated {
                let link = Note.Link(attempt: id, displayed: nil, statedCarbohydrate: stated)
                let note = Note(createdAt: TestAttempt.takenAt, screen: "Capture/MealReview", text: "about half", buildStamp: "b", link: link)
                try NoteRow(note, pull: UUID(), sha256: "s").insert(db)
            }
        }
    }
}

extension AttemptRecord {
    var estimate: Estimate {
        get throws {
            guard case .estimate(let estimate) = outcome else { throw Refusal("not an estimate: \(outcome)") }
            return estimate
        }
    }
}

extension Report {
    /// A table's rows by column, as the JSON has them.
    func rows(_ table: String) throws -> [[String: Any]] {
        let json = try #require(JSONSerialization.jsonObject(with: json()) as? [String: Any])
        return try #require(json[table] as? [[String: Any]])
    }

    var skips: [String: Int] { Dictionary(uniqueKeysWithValues: skipped.filter { $0.count > 0 }.map { ($0.reason, $0.count) }) }

    func status(of attempt: UUID) throws -> String? {
        try rows("captures").first { $0["attempt"] as? String == attempt.uuidString }?["status"] as? String
    }
}

/// A calibration file with these factors, for the density the test foods have.
enum TestCalibration {
    static func file(_ factors: [(food: String, method: String, factor: Double)], in folder: URL) throws -> URL {
        let file = folder.appending(path: "\(UUID().uuidString).json")
        let lines = factors.map {
            #"{ "food": "\#($0.food)", "key": "\#($0.method)", "factor": \#($0.factor), "status": "calibrated", "device_verified": false, "density": 0.8 }"#
        }
        try Data("""
            { "lineage": { "code_commit": "c", "datasets": [], "samples_sha256": "s", "split_seed": 0, "estimator_commit": "e" },
              "licence": { "sources": [], "strictest": [], "attribution": "" }, "factors": [\(lines.joined(separator: ","))] }
            """.utf8).write(to: file)
        return file
    }
}
