import Estimation
import Foundation
import GRDB
import Training

/// Why a capture is in no accuracy figure (8.5, 1.5, 5.3).
enum AccuracySkip: String, CaseIterable {
    case partialRecord = "partial weighed record"
    case statedAmount = "stated amount only"
    case stubModel = "stub model"
    case usedForTraining = "used for training"
    case missingBundle = "missing bundle"
    case notReplayable = "not replayable"
    /// The app's form of a stored value has changed since.
    case unreadable = "written by a build this medata cannot read"
}

/// What becomes of a weighed capture in a report of accuracy.
enum Standing: Equatable {
    case scored
    /// It may have been used to fit a calibration (7.6).
    case fitSide
    /// A refusal, an error, or an estimate with no carbohydrate total.
    case noEstimate
    /// A weighed food has no carbohydrate value, so there is no total to score against.
    case noTruth
    case skipped(AccuracySkip)

    var name: String {
        switch self {
        case .scored: "scored"
        case .fitSide: "fit side"
        case .noEstimate: "no estimate"
        case .noTruth: "no weighed carbohydrate"
        case .skipped(let reason): reason.rawValue
        }
    }
}

/// A capture whose meal was weighed, wholly or partly, or whose amount was only stated in a note.
struct WeighedCapture {
    var row: CaptureRow
    /// Nothing for a stated amount, and for a record this build of the tool cannot read.
    var record: WeighedRecord?

    /// Whether its food may be read at all: a stub's estimate says nothing, and a capture used for
    /// training is in no benchmark set (1.5, 5.3).
    var isEvidence: Bool {
        record != nil && !row.isStub && row.use != .training
    }

    /// Why it is not scored, as far as the index tells; nothing for a capture to replay and score.
    var standing: Standing? {
        if row.weighed == .none { return .skipped(.statedAmount) }
        guard let record else { return .skipped(.unreadable) }
        if !record.isComplete { return .skipped(.partialRecord) }
        if row.isStub { return .skipped(.stubModel) }
        if row.use == .training { return .skipped(.usedForTraining) }
        if row.split == .fit { return .fitSide }
        return record.carbohydrate == nil ? .noTruth : nil
    }
}

extension CaptureRow {
    /// Any model of the attempt was a stub.
    var isStub: Bool {
        [segmenterSource, reconstructionSource, depthCompletionSource].contains(.stub)
    }
}

extension Corpus {
    /// By time.
    func weighedCaptures() throws -> [WeighedCapture] {
        let records = try stored(WeighedRecord.self, in: "weighed").values
        return try index.read { db in
            try CaptureRow.fetchAll(db, sql: """
                SELECT * FROM captures
                WHERE weighed != 'none' OR attempt IN (SELECT attempt FROM notes WHERE stated_carbohydrate IS NOT NULL)
                ORDER BY time, attempt
                """).map { WeighedCapture(row: $0, record: records[$0.attempt]) }
        }
    }

    /// The JSON a table has for each attempt, and how many were left out because this build cannot read them.
    func stored<Value: Decodable>(_ type: Value.Type, in table: String, _ column: String = "record") throws -> (values: [UUID: Value], unreadable: Int) {
        let rows = try index.read { try Row.fetchAll($0, sql: "SELECT attempt, \(column) FROM \(table)") }
        let values = rows.compactMap { row -> (UUID, Value)? in
            (try? JSONDecoder().decode(type, from: Data((row[column] as String).utf8))).map { (row["attempt"], $0) }
        }
        return (Dictionary(uniqueKeysWithValues: values), rows.count - values.count)
    }
}

extension [RecordedModel] {
    /// `stub` where any model was one, else `host` where any was a Mac's, else `bundled` (1.5, 17.5).
    var source: ModelSource {
        [.stub, .host].first { source in contains { $0.identity.source == source } } ?? .bundled
    }
}

extension EstimateOutcome {
    /// What it came to instead of an estimate.
    var failure: String? {
        switch self {
        case .estimate: nil
        case .refused(let reason, _): reason.rawValue
        case .failed(let kind, _): kind ?? "error"
        }
    }
}
