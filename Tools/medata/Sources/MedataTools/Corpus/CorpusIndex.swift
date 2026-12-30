import Estimation
import Foundation
import GRDB
import Training

/// The tables of the corpus's `index.sqlite` (training design, Mac: corpus).
enum CorpusIndex {
    /// Whatever is joined to a capture goes with its row, by a cascade.
    static func create(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE pulls (
                id               TEXT    PRIMARY KEY,
                pulled_at        TEXT    NOT NULL,
                device           TEXT    NOT NULL,
                manifest_id      TEXT    NOT NULL,
                database_id      TEXT,
                build_stamp      TEXT    NOT NULL,
                captures_added   INTEGER NOT NULL,
                notes_added      INTEGER NOT NULL,
                captures_removed INTEGER NOT NULL,
                unjoined         INTEGER NOT NULL
            );

            CREATE TABLE captures (
                attempt                  TEXT    PRIMARY KEY,
                pull                     TEXT    NOT NULL,
                time                     TEXT,
                database_id              TEXT,
                result                   TEXT,
                refusal_reason           TEXT,
                path                     TEXT,
                methods                  TEXT    NOT NULL,
                chosen_method            TEXT,
                build_stamp              TEXT,
                split                    TEXT,
                segmenter_source         TEXT,
                segmenter_version        TEXT,
                reconstruction_source    TEXT,
                reconstruction_version   TEXT,
                depth_completion_source  TEXT,
                depth_completion_version TEXT,
                food_list_version        TEXT,
                database_edition         TEXT,
                remote_supplied          INTEGER NOT NULL,
                recorded                 INTEGER NOT NULL,
                weighed                  TEXT    NOT NULL,
                use                      TEXT,
                has_bundle               INTEGER NOT NULL,
                bundle_bytes             INTEGER,
                bundle_sha256            TEXT,
                unjoined_reason          TEXT
            );

            CREATE TABLE log_entries (
                attempt TEXT PRIMARY KEY REFERENCES captures(attempt) ON DELETE CASCADE,
                entry   TEXT NOT NULL
            );

            CREATE TABLE weighed (
                attempt TEXT PRIMARY KEY REFERENCES captures(attempt) ON DELETE CASCADE,
                record  TEXT NOT NULL
            );

            CREATE TABLE corrections (
                attempt TEXT PRIMARY KEY REFERENCES captures(attempt) ON DELETE CASCADE,
                record  TEXT NOT NULL
            );

            CREATE TABLE remote_answers (
                attempt TEXT NOT NULL REFERENCES captures(attempt) ON DELETE CASCADE,
                model   TEXT NOT NULL,
                record  TEXT NOT NULL,
                PRIMARY KEY (attempt, model)
            );

            CREATE TABLE notes (
                id                  TEXT PRIMARY KEY,
                pull                TEXT NOT NULL,
                created_at          TEXT NOT NULL,
                screen              TEXT NOT NULL,
                text                TEXT NOT NULL,
                attempt             TEXT REFERENCES captures(attempt) ON DELETE CASCADE,
                refusal_reason      TEXT,
                stated_carbohydrate INTEGER,
                screenshot          TEXT,
                sha256              TEXT NOT NULL,
                unjoined_reason     TEXT
            );
            CREATE INDEX notes_attempt ON notes (attempt);

            CREATE TABLE remote_scores (
                attempt        TEXT    NOT NULL REFERENCES captures(attempt) ON DELETE CASCADE,
                model          TEXT    NOT NULL,
                request_sha256 TEXT    NOT NULL,
                method         TEXT,
                rescore        INTEGER NOT NULL,
                outcome        TEXT    NOT NULL,
                latency_ms     INTEGER,
                cost           REAL,
                file           TEXT    NOT NULL,
                PRIMARY KEY (attempt, model, request_sha256)
            );
            """)
        try createSpoken(db)
    }

    /// The kept spoken requests (voice design, What is kept of a request). Each is `spoken/<id>.json`,
    /// joined to no capture.
    static func createSpoken(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS spoken (
                id      TEXT PRIMARY KEY,
                pull    TEXT NOT NULL,
                at      TEXT NOT NULL,
                route   TEXT NOT NULL,
                request TEXT NOT NULL,
                outcome TEXT NOT NULL,
                sha256  TEXT NOT NULL
            );
            """)
    }
}

/// A row of the index: each column is a member's name in snake case, and an identity is text.
protocol IndexRow: Codable, Equatable, Sendable, FetchableRecord, PersistableRecord {}

extension IndexRow {
    static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }
    static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy { .uppercaseString }
}

/// One manifest of the phone's whose files and snapshot were added.
struct PullRow: IndexRow {
    static let databaseTableName = "pulls"

    var id: UUID
    var pulledAt: Date
    var device: String
    var manifestId: UUID
    var databaseId: UUID?
    var buildStamp: String
    var capturesAdded = 0
    var notesAdded: Int
    var capturesRemoved = 0
    var unjoined = 0

    init(id: UUID, pulledAt: Date, device: String, manifest: PullManifest, databaseId: UUID?, notesAdded: Int) {
        self.id = id
        self.pulledAt = pulledAt
        self.device = device
        manifestId = manifest.id
        self.databaseId = databaseId
        buildStamp = manifest.buildStamp
        self.notesAdded = notesAdded
    }
}

/// What a capture may be used for (5.3).
enum CaptureUse: String, Sendable, Codable, CaseIterable {
    case training, evaluation
}

/// One attempt of which the phone has recorded something. A member is nothing where the phone's
/// log has no entry to read it from.
struct CaptureRow: IndexRow {
    static let databaseTableName = "captures"

    enum Weighed: String, Sendable, Codable {
        case none, partial, complete
    }

    var attempt: UUID
    /// The pull that first named it.
    var pull: UUID
    var time: Date?
    /// Of the phone's database it came from.
    var databaseId: UUID?
    var result: AttemptResult?
    var refusalReason: RefusalReason?
    var path: CapturePath?
    /// Every method worked out, by name.
    var methods: [String] = []
    var chosenMethod: String?
    var buildStamp: String?
    /// Nothing until there is a weighed record; then it stays (7.6).
    var split: CalibrationSplit?
    var segmenterSource: ModelSource?
    var segmenterVersion: String?
    var reconstructionSource: ModelSource?
    var reconstructionVersion: String?
    var depthCompletionSource: ModelSource?
    var depthCompletionVersion: String?
    var foodListVersion: String?
    var databaseEdition: String?
    /// A remote model's answer became the estimate after the phone refused.
    var remoteSupplied = false
    /// The attempt has, or had, a meal.
    var recorded = false
    var weighed = Weighed.none
    var use: CaptureUse?
    var hasBundle = false
    var bundleBytes: Int?
    var bundleSha256: String?
    var unjoinedReason: String?

    init(attempt: UUID, pull: UUID, databaseId: UUID?) {
        self.attempt = attempt
        self.pull = pull
        self.databaseId = databaseId
    }

    /// Takes over what the phone's log says of the attempt.
    mutating func take(_ row: Snapshot.LogRow) {
        time = row.time
        result = row.result
        path = row.path
        guard let entry = row.entry else { return }
        refusalReason = entry.refusal
        methods = Set(entry.foods.flatMap(\.methods.keys)).sorted()
        chosenMethod = entry.chosenMethod
        buildStamp = entry.buildStamp
        for model in entry.models {
            let (source, version) = (model.identity.source, model.identity.version)
            switch model.role {
            case .segmenter: (segmenterSource, segmenterVersion) = (source, version)
            case .reconstruction: (reconstructionSource, reconstructionVersion) = (source, version)
            case .depthCompletion: (depthCompletionSource, depthCompletionVersion) = (source, version)
            }
        }
        foodListVersion = entry.foodListVersion
        databaseEdition = entry.foodDatabaseEdition
        remoteSupplied = entry.remote?.suppliedEstimate ?? false
    }

    /// Takes over the meal's weighed record. The side of the split is the one the first pull with
    /// a record gives, so a partial record completed later stays on the fit side.
    mutating func take(_ record: WeighedRecord) {
        weighed = record.isComplete ? .complete : .partial
        split = split ?? CalibrationSplit.side(attempt: attempt, isComplete: record.isComplete)
    }
}

/// One note, with what it is joined by.
struct NoteRow: IndexRow {
    static let databaseTableName = "notes"

    var id: UUID
    var pull: UUID
    var createdAt: Date
    var screen: String
    var text: String
    /// Of the attempt it is about; nothing for a note raised anywhere else.
    var attempt: UUID?
    var refusalReason: String?
    var statedCarbohydrate: Int?
    /// The screenshot's name in `notes/`.
    var screenshot: String?
    /// Of the note's JSON file.
    var sha256: String
    var unjoinedReason: String?

    init(_ note: Note, pull: UUID, sha256: String) {
        id = note.id
        self.pull = pull
        createdAt = note.createdAt
        screen = note.screen
        text = note.text
        attempt = note.link?.attempt
        refusalReason = note.link?.refusalReason
        statedCarbohydrate = note.link?.statedCarbohydrate
        screenshot = note.screenshot?.file
        self.sha256 = sha256
    }
}

/// One kept spoken request. What it holds is read from its file.
struct SpokenRow: IndexRow {
    static let databaseTableName = "spoken"

    var id: UUID
    /// The pull that brought the file as it is.
    var pull: UUID
    var at: Date
    var route: SpokenRequestRecord.Route
    var request: String
    var outcome: SpokenRequestRecord.Outcome
    /// Of the file, which changes when the request is undone.
    var sha256: String

    init(_ record: SpokenRequestRecord, pull: UUID, sha256: String) {
        id = record.id
        self.pull = pull
        at = record.at
        route = record.route
        request = record.request
        outcome = record.outcome
        self.sha256 = sha256
    }
}
