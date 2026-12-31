import Foundation
import GRDB
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// `medata pull` against a folder standing in for the phone (training section 15; training design,
/// Pull). What a stopped pull leaves is in `StoppedPullTests`.
@MainActor
struct PullTests {
    private let phone: TestPhone
    private let test: TestCorpus
    private var corpus: Corpus { test.corpus }

    init() throws {
        phone = try TestPhone()
        test = try TestCorpus()
    }

    // MARK: 1. Manifest

    @Test(arguments: ["off", "no manifest", "no phone"])
    func withDeveloperModeOffOrNoManifestNothingIsCopied(_ cause: String) async throws {
        try await phone.attempt()
        try phone.note()
        await phone.publish()
        let container = phone.container
        switch cause {
        case "off":
            phone.developerMode.isOn = false
            await phone.publish()
        case "no manifest": try FileManager.default.removeItem(at: phone.folder.appending(path: PullFolder.manifest))
        default: container.failing = [PullFolder.manifest]
        }
        let before = try test.state()
        var said: [String] = []
        #expect(throws: Refusal("developer mode is off on the phone; nothing copied")) { try test.pull(container, removePulled: true) { said.append($0) } }
        #expect(container.copied == [PullFolder.manifest] && container.sent.isEmpty)
        #expect(try test.state() == before)
        #expect(try test.strings("SELECT id FROM pulls") == [])
        // What the transport says of it is said too, as the phone may not be there at all.
        #expect(said.isEmpty == (cause == "off"))
    }

    // MARK: 2. Plan

    @Test func theSizeIsSaidBeforeTheFirstCopyThenEachFilesSizeAndTimeAndThenThoseOfThePull() async throws {
        let attempt = try await phone.attempt()
        let (pictured, bare) = (try phone.note(attempt), try phone.note(screenshot: nil))
        await phone.publish()
        var lines: [String] = []
        let container = phone.container
        container.willCopy = { name in
            lines.append("copy \(name)")
            if name == PullFolder.snapshot { usleep(60_000) }
        }
        try test.pull(container) { lines.append($0) }

        let manifest = try phone.manifest()
        let sizes = [try #require(manifest.snapshot).bytes] + manifest.notes.flatMap { [$0.json.bytes] + ($0.screenshot.map { [$0.bytes] } ?? []) }
            + manifest.bundles.map(\.bytes)
        func text(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .file).locale(Locale(identifier: "en_IE"))) }
        #expect(lines.first == "copy \(PullFolder.manifest)")
        #expect(lines.dropFirst().first == "5 files, \(text(sizes.reduce(0, +))) to copy")
        let rest = Array(lines.dropFirst(2))
        #expect(rest.count == 11)
        let names = stride(from: 0, to: 10, by: 2).map { rest[$0].replacing("copy ", with: "") }
        #expect(names.first == PullFolder.snapshot)
        #expect(Set(names) == [
            PullFolder.snapshot, TestPhone.note(pictured), TestPhone.screenshot(pictured), TestPhone.note(bare), TestPhone.bundle(attempt),
        ])
        /// The time a line ends with, after what it is to begin with.
        func time(_ line: String, after start: String) throws -> Int {
            #expect(line.hasPrefix(start) && line.hasSuffix(" ms"))
            return try #require(Int(line.dropFirst(start.count).dropLast(3)), "\(line)")
        }
        let times = try names.enumerated().map { index, name in
            let size = text(try Data(contentsOf: phone.folder.appending(path: name)).count)
            return try time(rest[2 * index + 1], after: "\(index + 1)/5 \(name) \(size), ")
        }
        // The snapshot's copy was made to take 60 ms.
        #expect(times[0] >= 60)
        #expect(try time(rest[10], after: "5 files, \(text(sizes.reduce(0, +))) copied; the pull took ") >= times.reduce(0, +))

        // Nothing new: the manifest alone is copied, and is not counted.
        lines = []
        try test.pull(phone.container) { lines.append($0) }
        #expect(lines.count == 1)
        _ = try time(try #require(lines.last), after: "0 files, 0 bytes copied; the pull took ")
    }

    @Test func bundlesAreCopiedOnlyWhenAskedForAndThenJoinWhatIsThere() async throws {
        let attempt = try await phone.attempt()
        let note = try phone.note(attempt)
        await phone.publish()

        let plain = phone.container
        let first = try test.pull(plain, bundles: false)
        #expect(!plain.copied.contains(TestPhone.bundle(attempt)))
        #expect((first.capturesAdded, first.bundlesAdded, first.notesAdded) == (1, 0, 1))
        #expect(try test.capture(attempt)?.hasBundle == false && test.state().names("captures") == [])

        // The phone has published nothing since.
        let asked = phone.container
        let second = try test.pull(asked)
        #expect(asked.copied == [PullFolder.manifest, TestPhone.bundle(attempt)])
        #expect((second.capturesAdded, second.bundlesAdded, second.notesAdded) == (0, 1, 0))
        #expect(second.unjoined.allSatisfy { $0.count == 0 })
        #expect(try test.capture(attempt)?.unjoinedReason == nil)
        #expect(try test.strings("SELECT id FROM notes WHERE unjoined_reason IS NULL") == [note.uuidString])
        #expect(try test.state() == direct(phone.container))
    }

    /// What one pull of it gives an empty corpus.
    private func direct(_ container: FakeContainer) throws -> CorpusState {
        let other = try TestCorpus()
        try other.pull(container)
        return try other.state()
    }

    // MARK: 3. Snapshot

    /// The corpus holds a capture whose meal has since been deleted, so a snapshot taken in would show.
    @Test(arguments: ["not copied", "corrupted", "damaged", "no database", "empty", "other tables", "no tables of training"])
    func aBadSnapshotAddsAndRemovesNothing(_ fault: String) async throws {
        let deleted = try await phone.attempt()
        try phone.note(deleted)
        await phone.publish()
        try test.pull(phone.container)
        let before = try test.state()
        try phone.delete(deleted)
        try await phone.attempt()
        try phone.note()
        await phone.publish()

        let container = phone.container
        // The check that refuses it, or the phone's build.
        var naming = "not copied whole"
        switch fault {
        case "not copied": container.failing = [PullFolder.snapshot]
        case "corrupted": container.corrupted = [PullFolder.snapshot]
        case "damaged":
            try phone.change { file in
                var data = try Data(contentsOf: file)
                // Pages in the middle of the file; its header and its schema are whole.
                let middle = data.count / 2 / 4096 * 4096
                data.replaceSubrange(middle..<(middle + 8192), with: Data(repeating: 0xA5, count: 8192))
                try data.write(to: file)
            }
            naming = "integrity check"
        case "no database":
            try phone.change { try Data("a file that is no database, however long it goes on".utf8).write(to: $0) }
            naming = "integrity check"
        case "empty":
            // An empty file is a database to SQLite, and passes its check.
            try phone.change { try Data().write(to: $0) }
            naming = TestPhone.build
        case "other tables":
            try phone.change { file in try DatabaseQueue(path: file.path).write { try $0.execute(sql: "ALTER TABLE estimation_log ADD COLUMN more TEXT") } }
            naming = TestPhone.build
        default:
            try phone.change { file in try DatabaseQueue(path: file.path).write { try $0.execute(sql: "DROP TABLE training_meta") } }
            naming = TestPhone.build
        }

        let refusal = #expect(throws: Refusal.self) { try test.pull(container, removePulled: true) }
        #expect(refusal?.description.contains(naming) == true)
        #expect(refusal?.description.hasSuffix("nothing added") == true)
        // A checksum that differs is tried once more, from the manifest on.
        let copies = [PullFolder.manifest, PullFolder.snapshot]
        #expect(container.copied == (fault == "corrupted" ? copies + copies : copies) && container.sent.isEmpty)
        #expect(try test.state() == before)
        #expect(try test.strings("SELECT count(*) FROM pulls") == ["1"])

        // The phone publishes again, and the pull goes through.
        await phone.publish()
        try test.pull(phone.container)
        #expect(try test.state() == direct(phone.container))
    }

    /// The phone publishes after each bundle, which can fall between the copy of the manifest and that of the snapshot.
    @Test func aSnapshotReplacedDuringThePullIsPulledFromItsOwnManifest() async throws {
        let first = try await phone.attempt()
        await phone.publish()
        let before = try phone.frozen()
        let second = try await phone.attempt()
        await phone.publish()

        // The first manifest read is the earlier one.
        let container = phone.container
        let manifest = phone.folder.appending(path: PullFolder.manifest)
        let later = try Data(contentsOf: manifest)
        try Data(contentsOf: before.folder.appending(path: PullFolder.manifest)).write(to: manifest)
        container.willCopy = { name in if name == PullFolder.snapshot { try? later.write(to: manifest) } }
        let outcome = try test.pull(container)
        #expect(outcome.notCopied == 0 && outcome.bundlesAdded == 2)
        #expect(Array(container.copied.prefix(4)) == [PullFolder.manifest, PullFolder.snapshot, PullFolder.manifest, PullFolder.snapshot])
        #expect(try test.capture(first)?.hasBundle == true && test.capture(second)?.hasBundle == true)
        #expect(try test.state() == direct(phone.container))
    }

    /// Tables the tool does not read may differ, so a phone behind the Mac can still be pulled from.
    @Test func otherTablesOfTheDatabaseMayDiffer() async throws {
        let attempt = try await phone.attempt()
        await phone.publish()
        try phone.change { file in try DatabaseQueue(path: file.path).write { try $0.execute(sql: "DROP TABLE dose_snapshot; CREATE TABLE another (x TEXT)") } }
        try test.pull(phone.container)
        #expect(try test.capture(attempt)?.hasBundle == true)
    }

    // MARK: 4. Files

    /// One file that arrives changed or not at all; the next run copies that one alone.
    @Test(arguments: ["bundle", "note", "screenshot"], [true, false])
    func aFileNotCopiedWholeIsCopiedAgainAndAlone(_ kind: String, isCorrupted: Bool) async throws {
        let (bad, good) = (try await phone.attempt(), try await phone.attempt())
        let (badNote, goodNote) = (try phone.note(bad), try phone.note(good))
        await phone.publish()
        let file = ["bundle": TestPhone.bundle(bad), "note": TestPhone.note(badNote), "screenshot": TestPhone.screenshot(badNote)][kind]!
        let container = phone.container
        if isCorrupted { container.corrupted = [file] } else { container.failing = [file] }

        var said: [String] = []
        let first = try test.pull(container) { said.append($0) }
        #expect(first.notCopied == 1 && said.contains { $0.contains("\(file) failed: ") })
        #expect(container.copied.count == 8)
        // The others are added; nothing of the bad file is in the corpus.
        let state = try test.state()
        #expect(state.names("captures") == Set(([good] + (kind == "bundle" ? [] : [bad])).map { "\($0.uuidString).medatabundle" }))
        #expect(state.names("notes") == Set(([goodNote] + (kind == "bundle" ? [badNote] : [])).flatMap { ["\($0.uuidString).json", "\($0.uuidString).png"] }))
        #expect(try test.capture(bad)?.hasBundle == (kind != "bundle"))

        let again = phone.container
        let second = try test.pull(again)
        #expect(again.copied == [PullFolder.manifest, file] && second.notCopied == 0)
        #expect(try test.state() == direct(phone.container))
    }

    /// The phone has published again, as it does each time the app is left. The snapshot of a
    /// database that has not changed is the same file, which the corpus has.
    @Test func aFileThatFailedIsCopiedAloneFromALaterManifestToo() async throws {
        let attempt = try await phone.attempt()
        let note = try phone.note(attempt)
        await phone.publish()
        let container = phone.container
        container.corrupted = [TestPhone.screenshot(note)]
        try test.pull(container)
        await phone.publish()

        let again = phone.container
        try test.pull(again)
        #expect(again.copied == [PullFolder.manifest, TestPhone.screenshot(note)])
        #expect(try test.state() == direct(phone.container))
    }

    // MARK: Kept spoken requests (voice 7.2)

    @Test func keptRequestsAreCopiedVerifiedAndIndexedAndASecondPullAddsNone() async throws {
        let dose = try phone.speakDose()
        let failed = phone.keep(SpokenRequestRecord(
            at: TestPhone.spokenAt + 60, route: .dictation, request: "food", received: ["text": .string("a zzzz")], outcome: .failed, buildStamp: TestPhone.build
        ))
        await phone.publish()
        #expect(try phone.manifest().spoken?.count == 2)

        let container = phone.container
        let first = try test.pull(container, bundles: false)
        #expect(first.spokenAdded == 2 && first.notCopied == 0 && first.unreadable == 0)
        #expect(Set(container.copied) == [PullFolder.manifest, PullFolder.snapshot, TestPhone.spoken(dose.id), TestPhone.spoken(failed.id)])
        for request in [dose, failed] {
            let file = corpus[Corpus.spoken(request.id)]
            #expect(try SpokenRequestRecord(json: Data(contentsOf: file)) == request)
            #expect(file.checksum == phone.folder.appending(path: TestPhone.spoken(request.id)).checksum)
        }
        let rows = try test.read { try SpokenRow.fetchAll($0, sql: "SELECT * FROM spoken ORDER BY at") }
        #expect(rows.map(\.id) == [dose.id, failed.id] && rows.map(\.outcome) == [.recorded, .failed])
        #expect(rows.map(\.request) == ["dose", "food"] && rows.map(\.route) == [.siri, .dictation] && rows.map(\.at) == [dose.at, failed.at])
        #expect(rows[0].sha256 == corpus[Corpus.spoken(dose.id)].checksum)
        #expect(first.report.text.contains("spoken_added"))

        let again = phone.container
        let second = try test.pull(again, bundles: false)
        #expect(again.copied == [PullFolder.manifest] && second.spokenAdded == 0)
        #expect(try test.strings("SELECT count(*) FROM spoken") == ["2"])
        #expect(try test.state().names("staging") == [])
    }

    @Test(arguments: [true, false])
    func aKeptRequestNotCopiedWholeIsNotAddedAndIsCopiedAgain(isCorrupted: Bool) async throws {
        let (bad, good) = (try phone.speakDose(4), try phone.speakDose(6))
        await phone.publish()
        let container = phone.container
        if isCorrupted { container.corrupted = [TestPhone.spoken(bad.id)] } else { container.failing = [TestPhone.spoken(bad.id)] }

        let first = try test.pull(container)
        #expect(first.notCopied == 1 && first.spokenAdded == 1)
        #expect(try test.state().names("spoken") == ["\(good.id.uuidString).json"])
        #expect(try test.strings("SELECT id FROM spoken") == [good.id.uuidString])

        let again = phone.container
        let second = try test.pull(again)
        #expect(again.copied == [PullFolder.manifest, TestPhone.spoken(bad.id)] && second.spokenAdded == 1 && second.notCopied == 0)
        #expect(try test.state() == direct(phone.container))
    }

    /// Its file on the phone changes, which no note's does.
    @Test func aRequestUndoneSinceItWasPulledIsCopiedAgain() async throws {
        let (undone, kept) = (try phone.speakDose(4), try phone.speakDose(6))
        await phone.publish()
        try test.pull(phone.container)

        phone.spoken.markUndone(try #require(undone.record))
        await phone.publish()
        let container = phone.container
        let second = try test.pull(container)

        #expect(container.copied == [PullFolder.manifest, TestPhone.spoken(undone.id)] && second.spokenAdded == 1)
        let read = try SpokenRequestRecord(json: Data(contentsOf: corpus[Corpus.spoken(undone.id)]))
        #expect(read.outcome == .undone && read.record == nil)
        #expect(try test.strings("SELECT outcome FROM spoken ORDER BY at, outcome") == ["recorded", "undone"])
        #expect(try SpokenRequestRecord(json: Data(contentsOf: corpus[Corpus.spoken(kept.id)])) == kept)
        #expect(try test.state() == direct(phone.container))
    }

    @Test func aManifestThatListsNoKeptRequestsIsPulledAsBefore() async throws {
        try phone.note(screenshot: nil)
        await phone.publish()
        var manifest = try phone.manifest()
        manifest.spoken = nil
        try manifest.encoded().write(to: phone.folder.appending(path: PullFolder.manifest))

        let outcome = try test.pull(phone.container)
        #expect(outcome.notesAdded == 1 && outcome.spokenAdded == 0)
    }

    // MARK: 5. Ingest

    @Test func aSecondPullOfTheSameManifestChangesNothing() async throws {
        let attempt = try await phone.attempt()
        try phone.note(attempt)
        try phone.note(screenshot: nil)
        await phone.publish()
        let first = try test.pull(phone.container)
        #expect((first.capturesAdded, first.bundlesAdded, first.notesAdded) == (1, 1, 2))

        func everything() throws -> [String: [String]] {
            var files: [String: [String]] = [:]
            for path in try FileManager.default.subpathsOfDirectory(atPath: corpus.folder.path()) {
                let attributes = try FileManager.default.attributesOfItem(atPath: corpus[path].path())
                files[path] = ["\(attributes[.systemFileNumber] ?? "")", "\(attributes[.modificationDate] ?? "")", corpus[path].checksum ?? ""]
            }
            return files
        }
        let before = try everything()
        #expect(before["index.sqlite"]?.last?.isEmpty == false)
        let container = phone.container
        let second = try test.pull(container)
        #expect(container.copied == [PullFolder.manifest])
        #expect((second.capturesAdded, second.bundlesAdded, second.notesAdded, second.removed.count, second.notCopied) == (0, 0, 0, 0, 0))
        #expect(second.report.text.contains("captures_added  bundles_added  notes_added  spoken_added  captures_removed\n0               0              0            0             0"))
        #expect(try everything() == before)
    }

    @Test func aLaterManifestWithNothingNewAddsNothing() async throws {
        let attempt = try await phone.attempt(weighed: nil, remote: TestAttempt.remote)
        try phone.note(attempt)
        await phone.publish()
        try test.pull(phone.container)
        let before = try test.state()
        try phone.database.write { try $0.execute(sql: "CREATE TABLE another (x TEXT)") }
        await phone.publish()
        let container = phone.container
        let second = try test.pull(container)
        #expect(container.copied == [PullFolder.manifest, PullFolder.snapshot])
        #expect((second.capturesAdded, second.bundlesAdded, second.notesAdded, second.removed.count) == (0, 0, 0, 0))
        #expect(try test.state().rows == before.rows)
        #expect(try test.strings("SELECT count(*) FROM pulls") == ["2"])
    }

    @Test func aCaptureHasEveryColumnOfTheDesign() async throws {
        let id = TestFoods.attempt(on: .score)
        try await phone.attempt(id, weighed: TestFoods.weighed(id, carbohydrate: 30), remote: TestAttempt.remote)
        await phone.publish()
        try test.pull(phone.container)

        let manifest = try phone.manifest()
        let pull = try #require(try test.read { try PullRow.fetchOne($0, sql: "SELECT * FROM pulls") })
        #expect(pull.device == "phone" && pull.manifestId == manifest.id && pull.databaseId == manifest.databaseID && pull.buildStamp == TestPhone.build)
        #expect((pull.capturesAdded, pull.notesAdded, pull.capturesRemoved, pull.unjoined) == (1, 0, 0, 0))
        #expect(abs(pull.pulledAt.timeIntervalSinceNow) < 60)

        let (columns, values) = try test.read { db in
            let row = try #require(try Row.fetchOne(db, sql: "SELECT * FROM captures"))
            return (Set(row.columnNames), Dictionary(uniqueKeysWithValues: row.map { ($0.0, $0.1) }))
        }
        let expected: [String: (any DatabaseValueConvertible)?] = [
            "attempt": id.uuidString, "pull": pull.id.uuidString, "time": "2027-01-15 08:00:00.250", "database_id": manifest.databaseID?.uuidString,
            "result": "estimate", "refusal_reason": nil, "path": "twoView", "methods": #"["depth","fused","own"]"#, "chosen_method": "depth",
            "build_stamp": TestPhone.build, "split": "score", "segmenter_source": "bundled", "segmenter_version": "seg-1",
            "reconstruction_source": "bundled", "reconstruction_version": "rec-2", "depth_completion_source": "bundled", "depth_completion_version": "pda-3",
            "food_list_version": FoodList.version, "database_edition": "edition-7", "remote_supplied": 0, "recorded": 1, "weighed": "complete",
            "use": nil, "has_bundle": 1, "bundle_bytes": manifest.bundles[0].bytes, "bundle_sha256": manifest.bundles[0].sha256, "unjoined_reason": nil,
        ]
        #expect(columns == Set(expected.keys))
        for (column, value) in expected { #expect(values[column] == value?.databaseValue ?? .null, "\(column)") }
        #expect(corpus[Corpus.bundle(id)].checksum == manifest.bundles[0].sha256)
        // The bundle opens as the phone wrote it.
        #expect(try CaptureBundle(contentsOf: corpus[Corpus.bundle(id)]).manifest.attempt == id)
        #expect(corpus[Corpus.snapshot].checksum == manifest.snapshot?.sha256)
    }

    @Test func aRefusalKeepsItsReasonAndThatARemoteModelSuppliedTheEstimate() async throws {
        let refused = try await phone.attempt(isRecorded: false, remote: TestAttempt.remote) { .refused(.noScale, partial: $0) }
        let alone = try await phone.attempt(isRecorded: false) { _ in .refused(.noFood, partial: nil) }
        let failed = try await phone.attempt(isRecorded: false) { _ in .failed(kind: "out of memory", partial: nil) }
        await phone.publish()
        try test.pull(phone.container)
        let rows: [CaptureRow] = try [refused, alone, failed].map { try #require(try test.capture($0)) }
        #expect(rows.map(\.result) == [.refusal, .refusal, .error])
        #expect(rows.map(\.refusalReason) == [.noScale, .noFood, nil])
        #expect(rows.map(\.remoteSupplied) == [true, false, false])
        #expect(rows.map(\.recorded) == [false, false, false] && rows.map(\.hasBundle) == [true, true, true])
        #expect(rows.map(\.weighed) == [.none, .none, .none] && rows.map(\.split) == [nil, nil, nil])
    }

    /// 17.5.
    @Test func anAttemptWithAHostModelIsKeptWithThatSource() async throws {
        let id = try await phone.attempt(sources: [.bundled, .host, .stub])
        await phone.publish()
        try test.pull(phone.container)
        let row = try #require(try test.capture(id))
        #expect([row.segmenterSource, row.reconstructionSource, row.depthCompletionSource] == [.bundled, .host, .stub])
        #expect(row.hasBundle)
    }

    /// 7.6: a side is taken when there is first a weighed record, and kept.
    @Test func theSideOfTheSplitIsTheFirstRecordsAndStays() async throws {
        let (scored, fitted) = (TestFoods.attempt(on: .score), TestFoods.attempt(on: .fit))
        let (completed, unweighed) = (TestFoods.attempt(on: .score), TestFoods.attempt(on: .score))
        let partial = WeighedRecord(
            meal: completed, enteredAt: TestAttempt.takenAt, databaseEdition: "edition-7",
            foods: [.init(food: "white_rice", grams: 100, carbohydrate: 30), .init(food: "chips", grams: nil, carbohydrate: nil)]
        )
        try await phone.attempt(scored, weighed: TestFoods.weighed(scored, carbohydrate: 30))
        try await phone.attempt(fitted, weighed: TestFoods.weighed(fitted, carbohydrate: 30))
        try await phone.attempt(completed, weighed: partial)
        try await phone.attempt(unweighed)
        await phone.publish()
        try test.pull(phone.container)
        func rows() throws -> [CaptureRow] { try [scored, fitted, completed, unweighed].map { try #require(try test.capture($0)) } }
        #expect(try rows().map(\.split) == [.score, .fit, .fit, nil])
        #expect(try rows().map(\.weighed) == [.complete, .complete, .partial, .none])

        for id in [completed, unweighed] { try phone.weigh(TestFoods.weighed(id, carbohydrate: 30)) }
        await phone.publish()
        try test.pull(phone.container)
        #expect(try rows().map(\.split) == [.score, .fit, .fit, .score])
        #expect(try rows().map(\.weighed) == [.complete, .complete, .complete, .complete])
        let record = try #require(try test.strings("SELECT record FROM weighed WHERE attempt = '\(completed.uuidString)'").first)
        #expect(try JSONDecoder().decode(WeighedRecord.self, from: Data(record.utf8)) == TestFoods.weighed(completed, carbohydrate: 30))
    }

    /// The index holds its own copy of each, which outlasts the phone's.
    @Test func theLogEntryTheCorrectionsAndTheAnswerAreCopied() async throws {
        let corrections = [
            Correction(at: Date(milliseconds: 1_800_000_010_123), change: .food(row: 1, to: .named("Risotto"), from: .allFoods)),
            Correction(
                at: Date(milliseconds: 1_800_000_011_000), author: .model(identifier: "claude-sonnet-5-6"),
                change: .remote(RemoteApplication(way: .whole, tag: "sonnet5.6", foods: []))
            ),
        ]
        let id = try await phone.attempt(remote: TestAttempt.remote, corrections: corrections)
        // Made with developer mode off: no capture, so none of its corrections either.
        try await phone.record(UUID(), remote: TestAttempt.remote, corrections: [Correction(change: .portion(.half))])
        let entry = try #require(try phone.database.entries.entry(id))
        await phone.publish()
        try test.pull(phone.container)

        func one<Value: Decodable>(_ column: String, _ table: String) throws -> Value {
            let texts = try test.strings("SELECT \(column) FROM \(table)")
            #expect(texts.count == 1, "\(table)")
            return try JSONDecoder().decode(Value.self, from: Data(try #require(texts.first).utf8))
        }
        #expect(try one("entry", "log_entries") == entry)
        #expect(try one("record", "corrections") == corrections)
        #expect(try one("record", "remote_answers") == TestAttempt.remote)
        #expect(try test.strings("SELECT model FROM remote_answers") == ["claude-sonnet-5-6"])

        // `Delete collected data`: the meals stay, and so does the corpus.
        let before = try test.state()
        for store in [phone.database.entries, phone.bundles, phone.notes, phone.database.weighed] as [any CollectedKindStore] { try store.deleteAll() }
        await phone.publish()
        let after = try test.pull(phone.container)
        #expect(after.removed == [] && after.capturesAdded == 0)
        #expect(try test.state().rows == before.rows && test.state().names("captures") == before.names("captures"))
    }

    @Test func aNoteIsKeptWithWhatItHolds() async throws {
        let id = try await phone.attempt()
        let (linked, unlinked) = (try phone.note(id), try phone.note(screenshot: nil, text: "a \"quoted\" text"))
        await phone.publish()
        try test.pull(phone.container)
        func row(_ id: UUID) throws -> NoteRow { try #require(try test.read { try NoteRow.fetchOne($0, key: id.uuidString) }) }
        let note = try row(linked)
        #expect(note.createdAt == Date(timeIntervalSince1970: 1_800_000_000) && note.screen == "Capture/MealReview" && note.text == "é, twice the rice")
        #expect(note.attempt == id && note.statedCarbohydrate == 55 && note.refusalReason == nil && note.screenshot == "\(linked.uuidString).png")
        #expect(note.sha256 == corpus[Corpus.note(linked)].checksum && note.unjoinedReason == nil)
        #expect(corpus[Corpus.screenshot(linked)].checksum == Data("a png".utf8).sha256)
        let bare = try row(unlinked)
        #expect(bare.attempt == nil && bare.screenshot == nil && bare.unjoinedReason == nil && bare.text == "a \"quoted\" text")
    }

    /// 1.4: kept as the phone wrote it, with what the log's columns say, and counted.
    @Test func anEntryOfAnotherFormIsKeptAndCounted() async throws {
        let (id, other) = (try await phone.attempt(), try await phone.attempt())
        try phone.database.write { try $0.execute(sql: "UPDATE estimation_log SET entry = '{\"of\":\"another build\"}' WHERE attempt = ?", arguments: [id.uuidString]) }
        await phone.publish()
        let outcome = try test.pull(phone.container)
        #expect(outcome.unreadable == 1 && outcome.notCopied == 0)
        #expect(outcome.report.text.contains("written by a build this medata cannot read  1"))
        let row = try #require(try test.capture(id))
        #expect(row.result == .estimate && row.path == .twoView && row.recorded && row.hasBundle && row.chosenMethod == nil)
        #expect(try test.strings("SELECT entry FROM log_entries WHERE attempt = '\(id.uuidString)'") == [#"{"of":"another build"}"#])
        #expect(try test.capture(other)?.chosenMethod == "depth")
    }

    // MARK: 6. Joins

    @Test func whatHasNoBundleIsKeptWithTheReasonAndCounted() async throws {
        let logged = try await phone.attempt(hasBundle: false)
        // Meals whose capture nothing logged, weighed and noted later from their detail.
        let (weighed, noted) = (UUID(), UUID())
        try await phone.record(weighed, weighed: TestFoods.weighed(weighed, carbohydrate: 30))
        try await phone.record(noted)
        let whole = try await phone.attempt()
        for id in [logged, noted, whole] { try phone.note(id) }
        try phone.note()
        await phone.publish()

        let outcome = try test.pull(phone.container)
        #expect(outcome.unjoined.map(\.items) == ["log entries", "weighed records", "notes"] && outcome.unjoined.map(\.count) == [1, 1, 2])
        #expect(outcome.report.text.contains("notes            missing bundle  2"))
        for id in [logged, weighed, noted] {
            let row = try #require(try test.capture(id))
            #expect(row.unjoinedReason == "missing bundle" && !row.hasBundle && row.recorded)
        }
        #expect(try test.capture(whole)?.unjoinedReason == nil)
        #expect(try Set(test.strings("SELECT attempt FROM notes WHERE unjoined_reason = 'missing bundle'")) == [logged.uuidString, noted.uuidString])
        #expect(try test.strings("SELECT unjoined FROM pulls") == ["4"])

        // They go with their meals like any other.
        for id in [weighed, noted] { try phone.delete(id) }
        await phone.publish()
        #expect(try Set(test.pull(phone.container).removed) == [weighed, noted])
        #expect(try test.state().rows["weighed"] == [] && test.state().rows["notes"]?.count == 3)
    }

    // MARK: 7. Deletions

    @Test func aDeletedMealTakesItsCaptureAndNoOther() async throws {
        let (deleted, kept) = (UUID(), UUID())
        for id in [deleted, kept] {
            try await phone.attempt(id, weighed: TestFoods.weighed(id, carbohydrate: 30), remote: TestAttempt.remote, corrections: [Correction(change: .portion(.half))])
            try phone.note(id)
        }
        let unrecorded = try await phone.attempt(isRecorded: false)
        try phone.note(unrecorded)
        try phone.note()
        await phone.publish()
        try test.pull(phone.container)
        let answer = corpus["remote/\(deleted.uuidString)/model/request.json"]
        try FileManager.default.createDirectory(at: answer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: answer)
        let before = try test.state()

        try phone.delete(deleted)
        await phone.publish()
        let outcome = try test.pull(phone.container)
        #expect(outcome.removed == [deleted] && outcome.report.text.contains("removed\nattempt\n\(deleted.uuidString)"))
        let after = try test.state()
        #expect(!after.files.keys.contains { $0.contains(deleted.uuidString) })
        for (table, rows) in after.rows { #expect(rows == before.rows[table]?.filter { !$0.contains(deleted.uuidString) }, "\(table)") }
        #expect(after.names("captures").count == 2 && after.names("notes").count == 6)
        #expect(try test.strings("SELECT captures_removed FROM pulls ORDER BY pulled_at") == ["0", "1"])
        // Its row is not in the snapshot the corpus keeps either.
        #expect(try after == direct(phone.container))
    }

    /// Every meal deleted leaves the attempts that never were one.
    @Test func aDatabaseWithNoMealsTakesOnlyWhatWasRecorded() async throws {
        let (meals, unrecorded) = ([try await phone.attempt(), try await phone.attempt()], try await phone.attempt(isRecorded: false))
        await phone.publish()
        try test.pull(phone.container)
        for meal in meals { try phone.delete(meal) }
        await phone.publish()
        #expect(try Set(test.pull(phone.container).removed) == Set(meals))
        #expect(try test.state().names("captures") == ["\(unrecorded.uuidString).medatabundle"])
        #expect(try test.strings("SELECT attempt FROM captures") == [unrecorded.uuidString])
    }

    /// A build with other tables makes the phone's database anew, and none of the earlier meals is in it.
    @Test func aSnapshotOfAnotherDatabaseRemovesNothing() async throws {
        let ids = [try await phone.attempt(), try await phone.attempt(isRecorded: false)]
        try phone.note(ids[0])
        await phone.publish()
        try test.pull(phone.container)
        let before = try test.state()

        let anew = try TestPhone()
        await anew.publish()
        let outcome = try test.pull(anew.container)
        #expect(outcome.removed == [])
        #expect(try test.state().rows == before.rows)
        #expect(try test.state().names("captures") == before.names("captures") && test.state().names("notes") == before.names("notes"))

        // What the new one records is added beside it, and what is deleted there goes alone.
        let (first, second) = (try await anew.attempt(), try await anew.attempt())
        await anew.publish()
        try test.pull(anew.container)
        try anew.delete(first)
        await anew.publish()
        #expect(try test.pull(anew.container).removed == [first])
        #expect(try Set(test.strings("SELECT attempt FROM captures")) == Set((ids + [second]).map(\.uuidString)))
    }

    /// Recorded after the pull that first saw it.
    @Test func anAttemptRecordedLaterGoesWithItsMeal() async throws {
        let id = try await phone.attempt(isRecorded: false)
        await phone.publish()
        try test.pull(phone.container)
        #expect(try test.capture(id)?.recorded == false)
        try await phone.record(id)
        await phone.publish()
        try test.pull(phone.container)
        #expect(try test.capture(id)?.recorded == true)
        try phone.delete(id)
        await phone.publish()
        #expect(try test.pull(phone.container).removed == [id])
    }

    // MARK: 8. Removal

    private func pulled() throws -> [PulledBundles] {
        let inbox = phone.folder.appending(path: PullFolder.inbox)
        let files = try Corpus.files(in: inbox).filter { $0.pathExtension == "json" }
        return try files.map { try PulledBundles(json: Data(contentsOf: $0)) }
    }

    @Test func removePulledListsTheBundlesTheCorpusHoldsWholeAndTheAppRemovesThose() async throws {
        let (whole, changed, lost) = (try await phone.attempt(), try await phone.attempt(), try await phone.attempt())
        try phone.note(whole)
        await phone.publish()
        let plain = phone.container
        try test.pull(plain)
        #expect(plain.sent == [])
        // A bundle recorded since is on the phone alone, and two of the corpus's own are no longer what was pulled.
        let new = try await phone.attempt()
        try Data("changed".utf8).write(to: corpus[Corpus.bundle(changed)])
        try FileManager.default.removeItem(at: corpus[Corpus.bundle(lost)])
        await phone.publish()

        let container = phone.container
        try test.pull(container, bundles: false, removePulled: true)
        let name = try #require(container.sent.first?.wholeMatch(of: #/inbox/pulled-([0-9A-F-]{36})\.json/#)).output.1
        #expect(container.sent == ["inbox/pulled-\(name).json", "inbox/pulled-\(name).ready"])
        let listed = try phone.manifest().bundles.filter { $0.attempt == whole }
        #expect(try pulled() == [PulledBundles(bundles: listed)])

        let rows = try phone.database.count("estimation_log")
        await phone.open()
        let left = try FileManager.default.contentsOfDirectory(atPath: phone.folder.appending(path: "bundles").path)
        #expect(Set(left) == Set([changed, lost, new].map { "\($0.uuidString).medatabundle" }))
        #expect(try phone.database.count("estimation_log") == rows && Corpus.files(in: phone.folder.appending(path: "notes")).count == 2)
        #expect(try Corpus.files(in: phone.folder.appending(path: PullFolder.inbox)) == [])

        // The corpus keeps what the phone no longer has.
        await phone.publish()
        try test.pull(phone.container)
        #expect(try test.capture(whole)?.hasBundle == true && corpus[Corpus.bundle(whole)].isThere)
        #expect(try test.capture(lost)?.hasBundle == true && corpus[Corpus.bundle(lost)].isThere)
    }

    @Test func aBundleThatWasNotCopiedWholeIsNotListed() async throws {
        let (bad, good) = (try await phone.attempt(), try await phone.attempt())
        await phone.publish()
        let container = phone.container
        container.corrupted = [TestPhone.bundle(bad)]
        try test.pull(container, removePulled: true)
        #expect(try pulled().map { $0.bundles.map(\.attempt) } == [[good]])
    }

    /// The same manifest again, with nothing left to copy.
    @Test func removePulledIsDoneForWhatAnEarlierPullCopied() async throws {
        let id = try await phone.attempt()
        await phone.publish()
        try test.pull(phone.container)
        let container = phone.container
        try test.pull(container, removePulled: true)
        #expect(container.copied == [PullFolder.manifest])
        #expect(try pulled().map { $0.bundles.map(\.attempt) } == [[id]])
    }

    @Test(arguments: [".json", ".ready"])
    func aListThatIsNotSentWholeRemovesNothing(_ file: String) async throws {
        try await phone.attempt()
        await phone.publish()
        let container = phone.container
        container.failing = [file]
        #expect(try test.pull(container, removePulled: true).notCopied == 1)
        #expect(container.sent.count == (file == ".json" ? 0 : 1))
        await phone.open()
        #expect(try Corpus.files(in: phone.folder.appending(path: "bundles")).count == 1)
    }

    @Test func withNoBundleToRemoveNothingIsSent() async throws {
        try await phone.attempt()
        await phone.publish()
        let container = phone.container
        try test.pull(container, bundles: false, removePulled: true)
        #expect(container.sent == [])
    }

    /// Without `--remove-pulled`, and but for `inbox/` with it, a pull leaves the phone as it was.
    @Test(arguments: [false, true])
    func thePhoneIsLeftAsItWas(removePulled: Bool) async throws {
        let id = try await phone.attempt()
        try phone.note(id)
        await phone.publish()
        func files() throws -> [String: String] {
            let paths = try FileManager.default.subpathsOfDirectory(atPath: phone.folder.path)
            return Dictionary(uniqueKeysWithValues: paths.filter { !$0.hasPrefix("inbox") }.map { ($0, phone.folder.appending(path: $0).checksum ?? "folder") })
        }
        let before = try files()
        try test.pull(phone.container, removePulled: removePulled)
        #expect(try files() == before)
    }
}
