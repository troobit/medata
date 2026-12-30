import Foundation
import GRDB
import Training

/// One `medata pull`, by the eight steps of the training design (Pull).
///
/// A copied file stays in the staging folder until the index that lists it is written, so a pull
/// stopped anywhere has lost nothing, and the next one copies only what is missing.
struct Pull {
    var corpus: Corpus
    var phone: any PhoneContainer
    /// The phone's name, kept with the pull.
    var device: String
    var takesBundles = false
    var removesPulled = false
    var say: (String) -> Void = { print($0) }
    /// Called between one change and the next, where a test stops the pull as a kill would.
    var pause: () throws -> Void = {}

    private static let isOff = Refusal("developer mode is off on the phone; nothing copied")
    private static let differs = Refusal("its checksum differs")
    private static let snapshotDiffers = Refusal("the database snapshot was not copied whole: its checksum differs; nothing added")

    func run() throws -> Outcome {
        let start = ContinuousClock.now
        let id = UUID()
        let scratch = URL.temporaryDirectory.appending(path: "medata-pull-\(id.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        var outcome = Outcome()

        var manifest = try copyManifest(into: scratch)
        do {
            try take(manifest, pull: id, &outcome)
        } catch let error as Refusal where error == Self.snapshotDiffers {
            say("The phone may have published again since its manifest was read; both are copied once more")
            manifest = try copyManifest(into: scratch)
            try take(manifest, pull: id, &outcome)
        }
        try pause()

        if removesPulled { try handBack(manifest, pull: id, scratch: scratch, &outcome) }
        outcome.unjoined = try corpus.index.read(Self.unjoined)
        say("\(outcome.copied.files) files, \(Self.size(outcome.copied.bytes)) copied; the pull took \(Self.time(since: start))")
        return outcome
    }

    /// Copies what the manifest lists and the corpus has not, and adds it.
    private func take(_ manifest: PullManifest, pull id: UUID, _ outcome: inout Outcome) throws {
        guard manifest.developerMode, let snapshot = manifest.snapshotFile else { throw Self.isOff }
        try pause()

        let stage = try openStage(for: manifest, &outcome)
        let held = try held(of: manifest)
        let wanted = manifest.notes.flatMap(\.files) + manifest.requests.map(\.file) + (takesBundles ? manifest.bundles.map(\.file) : [])
        let missing = wanted.filter { !held.contains($0.place) && !stage.holds($0) }
        if try !missing.isEmpty || stage.folder.isThere || !isIngested(manifest) {
            let database = try copy([snapshot] + missing, of: manifest, into: stage, &outcome)
            try add(from: stage, of: manifest, database, pull: id, &outcome)
        }
        if outcome.notCopied == 0 { try stage.folder.removeIfThere() }
    }

    /// The files the corpus holds as this manifest lists them. A spoken request it has as it was
    /// before it was undone is not among them.
    private func held(of manifest: PullManifest) throws -> Set<String> {
        try corpus.index.read { db in
            let earlier = try manifest.requests.filter { listed in
                try String.fetchOne(db, sql: "SELECT sha256 FROM spoken WHERE id = ?", arguments: [listed.id.uuidString]) != listed.sha256
            }
            return try corpus.files(db).subtracting(earlier.map(\.file.place))
        }
    }

    private func isIngested(_ manifest: PullManifest) throws -> Bool {
        try corpus.index.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM pulls WHERE manifest_id = ?)", arguments: [manifest.id.uuidString]) == true
        }
    }

    // MARK: Steps 1 to 4

    private func copyManifest(into scratch: URL) throws -> PullManifest {
        let file = scratch.appending(path: "manifest.json")
        try file.removeIfThere()
        do {
            try phone.copy(from: "\(PullFolder.inContainer)/\(PullFolder.manifest)", to: file, bytes: nil)
        } catch {
            say("\(error)")
        }
        guard file.isThere else { throw Self.isOff }
        return try PullManifest(json: Data(contentsOf: file))
    }

    /// The staging folder of this manifest. The phone publishes each time the app is left, so a
    /// pull that was stopped is seldom run again on the same manifest: what it had copied is added
    /// first, with the snapshot it belongs to, and the rest of its folder is taken over.
    private func openStage(for manifest: PullManifest, _ outcome: inout Outcome) throws -> Stage {
        let stage = Stage(folder: corpus["staging/\(manifest.id.uuidString)"])
        guard !stage.folder.isThere, let left = try Corpus.files(in: corpus["staging"]).first.map(Stage.init) else { return stage }
        if let earlier = left.stoppedPull, let snapshot = earlier.snapshotFile, let file = place(of: snapshot, in: left) {
            try add(from: left, of: earlier, Snapshot(contentsOf: file, buildStamp: earlier.buildStamp), pull: UUID(), &outcome)
        }
        try left.folder.rename(onto: stage.folder)
        try pause()
        return stage
    }

    /// Copies each file that is not here yet, the snapshot first, which is read before any other is copied.
    private func copy(_ files: [File], of manifest: PullManifest, into stage: Stage, _ outcome: inout Outcome) throws -> Snapshot {
        let snapshot = files[0]
        let hasSnapshot = place(of: snapshot, in: stage) != nil
        let missing = hasSnapshot ? Array(files.dropFirst()) : files
        say("\(missing.count) files, \(Self.size(missing.map(\.bytes).reduce(0, +))) to copy")

        if !hasSnapshot, try !copy(snapshot, into: stage, "1/\(missing.count)", &outcome) {
            throw Refusal("the database snapshot was not copied whole; nothing added")
        }
        let database: Snapshot
        do {
            database = try Snapshot(contentsOf: place(of: snapshot, in: stage) ?? stage[snapshot], buildStamp: manifest.buildStamp)
        } catch {
            if !hasSnapshot { try stage.folder.removeIfThere() }
            throw error
        }
        try stage.keep(manifest)
        try pause()

        for (index, file) in missing.enumerated() where file.place != snapshot.place {
            if try !copy(file, into: stage, "\(index + 1)/\(missing.count)", &outcome) { outcome.notCopied += 1 }
        }
        return database
    }

    /// Copies one file into the staging folder and says so, with the time the copy and its check took. False where it does not arrive whole; a snapshot with another checksum throws `snapshotDiffers`.
    private func copy(_ file: File, into stage: Stage, _ number: String, _ outcome: inout Outcome) throws -> Bool {
        let start = ContinuousClock.now
        let partial = stage[file].appendingPathExtension("partial")
        try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try partial.removeIfThere()
        do {
            try phone.copy(from: "\(PullFolder.inContainer)/\(file.source)", to: partial, bytes: file.bytes)
            guard partial.checksum == file.sha256 else { throw Self.differs }
        } catch {
            try partial.removeIfThere()
            say("\(number) \(file.source) failed: \(error)")
            if file.place == Corpus.snapshot, error as? Refusal == Self.differs { throw Self.snapshotDiffers }
            return false
        }
        try partial.rename(onto: stage[file])
        say("\(number) \(file.source) \(Self.size(file.bytes)), \(Self.time(since: start))")
        outcome.copied = (outcome.copied.files + 1, outcome.copied.bytes + file.bytes)
        try pause()
        return true
    }

    /// Where there is a whole copy of the snapshot: in the staging folder, or in the corpus, where
    /// the pull that added it was stopped or had another file fail.
    private func place(of snapshot: File, in stage: Stage) -> URL? {
        [stage[snapshot], corpus[snapshot.place]].first { $0.checksum == snapshot.sha256 }
    }

    // MARK: Steps 5 to 7

    /// Adds every note, spoken request and bundle that the staging folder holds whole, and what the snapshot says,
    /// in one transaction of the index. The files are put in place by links, so one stopped before
    /// it is committed leaves the staging folder as it was.
    private func add(from stage: Stage, of manifest: PullManifest, _ database: Snapshot, pull id: UUID, _ outcome: inout Outcome) throws {
        let held = try held(of: manifest)
        let staged = Set(manifest.files.filter { !held.contains($0.place) && stage.holds($0) }.map(\.place))
        func isNew(_ files: [File]) -> Bool {
            files.contains { staged.contains($0.place) } && files.allSatisfy { held.contains($0.place) || staged.contains($0.place) }
        }
        let bundles = manifest.bundles.filter { isNew([$0.file]) }
        let whole = manifest.notes.filter { isNew($0.files) }
        // One this tool cannot read is left on the phone.
        let notes = whole.compactMap { listed in (try? Note(json: Data(contentsOf: stage[listed.files[0]]))).map { (listed, $0) } }
        let said = manifest.requests.filter { isNew([$0.file]) }
        let spoken = said.compactMap { listed in
            (try? SpokenRow(json: Data(contentsOf: stage[listed.file]), pull: id, databaseId: database.databaseID, sha256: listed.sha256)).map { (listed, $0) }
        }
        outcome.unreadable = database.unreadable + whole.count - notes.count + said.count - spoken.count
        guard try !bundles.isEmpty || !notes.isEmpty || !spoken.isEmpty || !isIngested(manifest) else { return }

        let files = (bundles.map(\.file) + notes.flatMap(\.0.files) + spoken.map(\.0.file)).filter { staged.contains($0.place) }
        var pull = PullRow(id: id, pulledAt: .now, device: device, manifest: manifest, databaseId: database.databaseID, notesAdded: notes.count)
        var removed: [UUID] = []
        try corpus.index.write { db in
            for file in files {
                // One that is there was put there by an ingest cut short: no row lists it.
                try corpus[file.place].removeIfThere()
                try FileManager.default.linkItem(at: stage[file], to: corpus[file.place])
                try pause()
            }
            pull.capturesAdded = try Self.write(database, bundles: bundles, notes: notes, pull: id, in: db)

            for (_, row) in spoken { try row.upsert(db) }

            // 7. A recorded capture of this same database whose meal it no longer holds.
            removed = try CaptureRow
                .fetchAll(db, sql: "SELECT * FROM captures WHERE recorded AND database_id = ? ORDER BY time, attempt", arguments: [database.databaseID?.uuidString])
                .map(\.attempt).filter { !database.events.contains($0) }
            for attempt in removed {
                _ = try corpus.remove(attempt, in: db)
                try pause()
            }
            pull.capturesRemoved = removed.count
            // And a spoken request of it whose record it no longer holds (voice 7.2).
            for row in try SpokenRow.fetchAll(db, sql: "SELECT * FROM spoken WHERE database_id = ? ORDER BY at, id", arguments: [database.databaseID?.uuidString]) {
                guard let record = try row.request().record, !database.holds(record) else { continue }
                try corpus[Corpus.spoken(row.id)].removeIfThere()
                try row.delete(db)
                try pause()
            }

            // 6. Whatever has no bundle to join.
            try db.execute(sql: """
                UPDATE captures SET unjoined_reason = CASE WHEN has_bundle THEN NULL ELSE 'missing bundle' END;
                UPDATE notes SET unjoined_reason =
                    CASE WHEN attempt NOT IN (SELECT attempt FROM captures WHERE has_bundle) THEN 'missing bundle' END;
                """)
            pull.unjoined = try Self.unjoined(db).map(\.count).reduce(0, +)
            try pull.insert(db)
            if let snapshot = manifest.snapshotFile, stage[snapshot].isThere { try stage[snapshot].rename(onto: corpus[snapshot.place]) }
            try pause()
        }
        outcome.capturesAdded += pull.capturesAdded
        outcome.bundlesAdded += bundles.count
        outcome.notesAdded += notes.count
        outcome.spokenAdded += spoken.count
        outcome.removed += removed
        try pause()
        for file in files {
            try stage[file].removeIfThere()
            try pause()
        }
    }

    /// Writes the rows, and gives how many captures the index did not have.
    private static func write(
        _ database: Snapshot, bundles: [PullManifest.Bundle], notes: [(PullManifest.Note, Note)], pull: UUID, in db: Database
    ) throws -> Int {
        var added = 0
        /// Changes an attempt's row, which is made where there is none.
        func change(_ attempt: UUID, _ change: (inout CaptureRow) -> Void) throws {
            let stored = try CaptureRow.fetchOne(db, key: attempt.uuidString)
            var row = stored ?? CaptureRow(attempt: attempt, pull: pull, databaseId: database.databaseID)
            if stored == nil { added += 1 }
            // It stays so: a deleted meal is told by this.
            if database.events.contains(attempt) { row.recorded = true }
            change(&row)
            try row.upsert(db)
        }
        func put(_ record: String, of attempt: UUID, in table: String, _ column: String = "record") throws {
            try db.execute(
                sql: "INSERT INTO \(table) (attempt, \(column)) VALUES (?, ?) ON CONFLICT (attempt) DO UPDATE SET \(column) = excluded.\(column)",
                arguments: [attempt.uuidString, record]
            )
        }

        for row in database.log {
            try change(row.attempt) { $0.take(row) }
            try put(row.text, of: row.attempt, in: "log_entries", "entry")
        }
        for record in database.weighed {
            try change(record.meal) { $0.take(record) }
            try put(json(record), of: record.meal, in: "weighed")
        }
        for bundle in bundles {
            try change(bundle.attempt) { ($0.hasBundle, $0.bundleBytes, $0.bundleSha256) = (true, bundle.bytes, bundle.sha256) }
        }
        for (listed, note) in notes {
            if let attempt = note.link?.attempt { try change(attempt) { _ in } }
            try NoteRow(note, pull: pull, sha256: listed.json.sha256).upsert(db)
        }

        let captures = try UUID.fetchSet(db, sql: "SELECT attempt FROM captures")
        for (meal, corrections) in database.corrections where captures.contains(meal) {
            try put(json(corrections), of: meal, in: "corrections")
        }
        for (meal, answer) in database.remoteAnswers where captures.contains(meal) {
            try db.execute(
                sql: "INSERT INTO remote_answers (attempt, model, record) VALUES (?, ?, ?) ON CONFLICT DO UPDATE SET record = excluded.record",
                arguments: [meal.uuidString, answer.modelIdentifier, json(answer)]
            )
        }
        return added
    }

    /// The items of the phone's log, its weighed records and its notes that name an attempt of
    /// which the corpus has no bundle.
    private static func unjoined(_ db: Database) throws -> [(items: String, count: Int)] {
        func count(_ table: String) throws -> Int {
            try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table) JOIN captures USING (attempt) WHERE NOT has_bundle") ?? 0
        }
        return [("log entries", try count("log_entries")), ("weighed records", try count("weighed")), ("notes", try count("notes"))]
    }

    // MARK: Step 8

    /// Asks the phone to remove each bundle of which the corpus holds a whole copy, read again
    /// here: once the app has done so there is no other. The empty `.ready` file goes last.
    private func handBack(_ manifest: PullManifest, pull: UUID, scratch: URL, _ outcome: inout Outcome) throws {
        let held = try corpus.index.read(corpus.files)
        let bundles = manifest.bundles.filter { held.contains($0.file.place) && corpus[$0.file.place].checksum == $0.sha256 }
        guard !bundles.isEmpty else { return }
        let list = scratch.appending(path: "pulled-\(pull.uuidString).json")
        let ready = list.deletingPathExtension().appendingPathExtension("ready")
        try PulledBundles(bundles: bundles).encoded().write(to: list)
        try Data().write(to: ready)
        for file in [list, ready] {
            do {
                try phone.copy(file, to: "\(PullFolder.inContainer)/\(PullFolder.inbox)/\(file.lastPathComponent)")
            } catch {
                say("\(file.lastPathComponent) failed: \(error)")
                outcome.notCopied += 1
                return
            }
            try pause()
        }
        say("the phone removes \(bundles.count) bundles, \(Self.size(bundles.map(\.bytes).reduce(0, +))), when Medata is next opened")
    }

    private static func size(_ bytes: Int) -> String {
        Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false).locale(Locale(identifier: "en_IE")))
    }

    private static func time(since start: ContinuousClock.Instant) -> String {
        "\(Int((ContinuousClock.now - start) / .milliseconds(1))) ms"
    }
}

// MARK: What it copies

extension Pull {
    /// A file the manifest lists: where it is in `developer/` on the phone, its path in the corpus
    /// and in the staging folder, and what a whole copy of it is.
    fileprivate struct File {
        var source: String
        var place: String
        var bytes: Int
        var sha256: String

        init(_ source: String, _ place: String, _ bytes: Int, _ sha256: String) {
            (self.source, self.place, self.bytes, self.sha256) = (source, place, bytes, sha256)
        }
    }

    /// The folder one pull copies into, with each file under the path it is to have in the corpus.
    fileprivate struct Stage {
        var folder: URL

        subscript(_ file: File) -> URL { folder.appending(path: file.place) }

        func holds(_ file: File) -> Bool { self[file].checksum == file.sha256 }

        /// Kept once the snapshot has been read, for a later pull to finish this one.
        func keep(_ manifest: PullManifest) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try manifest.encoded().write(to: folder.appending(path: "manifest.json"), options: .atomic)
        }

        var stoppedPull: PullManifest? {
            try? PullManifest(json: Data(contentsOf: folder.appending(path: "manifest.json")))
        }
    }
}

extension PullManifest {
    fileprivate var snapshotFile: Pull.File? {
        snapshot.map { Pull.File(PullFolder.snapshot, Corpus.snapshot, $0.bytes, $0.sha256) }
    }

    /// The spoken requests; none where the manifest says nothing of them.
    fileprivate var requests: [Spoken] { spoken ?? [] }

    /// The notes', the spoken requests' and the bundles'.
    fileprivate var files: [Pull.File] {
        notes.flatMap(\.files) + requests.map(\.file) + bundles.map(\.file)
    }
}

extension PullManifest.Note {
    /// The JSON file, then the screenshot where there is one.
    fileprivate var files: [Pull.File] {
        let note = Pull.File("notes/\(id.uuidString).json", Corpus.note(id), json.bytes, json.sha256)
        return [note] + (screenshot.map { [Pull.File("notes/\(id.uuidString).png", Corpus.screenshot(id), $0.bytes, $0.sha256)] } ?? [])
    }
}

extension PullManifest.Spoken {
    fileprivate var file: Pull.File {
        Pull.File("spoken/\(id.uuidString).json", Corpus.spoken(id), bytes, sha256)
    }
}

extension PullManifest.Bundle {
    fileprivate var file: Pull.File {
        Pull.File("bundles/\(attempt.uuidString).medatabundle", Corpus.bundle(attempt), bytes, sha256)
    }
}

// MARK: What it reports

extension Pull {
    enum Skip: String, CaseIterable, Sendable {
        case notCopied = "not copied whole"
        case unreadable = "written by a build this medata cannot read"
    }

    struct Outcome {
        var capturesAdded = 0
        var bundlesAdded = 0
        var notesAdded = 0
        /// New, or undone since they were last pulled.
        var spokenAdded = 0
        /// The captures whose meals were deleted on the phone.
        var removed: [UUID] = []
        /// What has no bundle to join, in the whole corpus.
        var unjoined: [(items: String, count: Int)] = []
        var notCopied = 0
        var unreadable = 0
        /// By this run, the snapshot included.
        var copied = (files: 0, bytes: 0)

        var report: Report {
            var skipped = SkipTally<Skip>()
            for _ in 0..<notCopied { skipped.add(.notCopied) }
            for _ in 0..<unreadable { skipped.add(.unreadable) }
            return Report(
                tables: [
                    Table(
                        title: "pull", columns: ["captures_added", "bundles_added", "notes_added", "spoken_added", "captures_removed"],
                        rows: [[.integer(capturesAdded), .integer(bundlesAdded), .integer(notesAdded), .integer(spokenAdded), .integer(removed.count)]]
                    ),
                    Table(title: "removed", columns: ["attempt"], rows: removed.map { [.text($0.uuidString)] }),
                    Table(title: "unjoined", columns: ["items", "reason", "count"], rows: unjoined.map { [.text($0.items), "missing bundle", .integer($0.count)] }),
                ],
                skipped: skipped
            )
        }
    }
}
