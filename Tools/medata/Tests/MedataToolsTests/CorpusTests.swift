import ArgumentParser
import Estimation
import Foundation
import GRDB
import Testing
import Training
@testable import MedataTools

/// `Corpus` and `medata corpus`: the one folder what is pulled is kept in, and the removal and the
/// use of a named capture (training 5.3, 15.3, 15.8).
@MainActor
struct CorpusTests {
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    /// Runs a command on a corpus, as the shell does.
    private func run(_ arguments: [String], on corpus: URL) throws {
        var command = try Medata.parseAsRoot(arguments + ["--corpus", corpus.path(percentEncoded: false)])
        try command.run()
    }

    // MARK: init

    @Test func initMakesAnEmptyCorpus() throws {
        let place = folder.url.appending(path: "a corpus")
        try run(["corpus", "init"], on: place)
        #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: place.appending(path: "corpus.json"))) as? [String: Int] == ["format": 1])
        let tables = try Corpus(place).index.read { try String.fetchSet($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        #expect(tables == ["pulls", "captures", "log_entries", "weighed", "corrections", "remote_answers", "notes", "spoken", "remote_scores"])
        #expect(try CorpusState(Corpus(place)).rows.values.allSatisfy(\.isEmpty))
    }

    /// A corpus of the earlier format has files and no `corpus.json`.
    @Test func initTouchesNoFolderThatHoldsAnything() throws {
        let file = folder.url.appending(path: "index.sqlite")
        try Data("mine".utf8).write(to: file)
        #expect(throws: Refusal.self) { try Corpus.create(at: folder.url) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path()) == ["index.sqlite"])
        #expect(try Data(contentsOf: file) == Data("mine".utf8))
    }

    // MARK: refusal

    @Test(arguments: [nil, #"{ "format": 2 }"#, #"{ "version": 1 }"#, "no JSON"])
    func aFolderWithNoCorpusOrOneOfAnotherFormatIsRefused(_ description: String?) throws {
        try Data("mine".utf8).write(to: folder.url.appending(path: "index.sqlite"))
        if let description { try Data(description.utf8).write(to: folder.url.appending(path: "corpus.json")) }
        #expect(throws: Refusal.self) { try Corpus(folder.url) }
        for command in [["corpus", "remove", UUID().uuidString], ["corpus", "use", UUID().uuidString, "none"]] {
            #expect(throws: Refusal.self) { try run(command, on: folder.url) }
        }
        #expect(try Data(contentsOf: folder.url.appending(path: "index.sqlite")) == Data("mine".utf8))
    }

    // MARK: remove

    @Test func removeTakesTheCaptureItsNotesAndEveryRowJoinedToIt() async throws {
        let phone = try TestPhone()
        let (removed, kept) = (UUID(), UUID())
        for id in [removed, kept] {
            try await phone.attempt(id, weighed: TestFoods.weighed(id, carbohydrate: 30), remote: TestAttempt.remote, corrections: [Correction(change: .portion(.half))])
            try phone.note(id)
        }
        let unlinked = try phone.note()
        await phone.publish()
        let test = try TestCorpus()
        try test.pull(phone.container)
        // What remote scoring keeps for a capture (8.8).
        for id in [removed, kept] {
            let answer = test.corpus["remote/\(id.uuidString)/model/request.json"]
            try FileManager.default.createDirectory(at: answer.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: answer)
            try test.execute("INSERT INTO remote_scores (attempt, model, request_sha256, rescore, outcome, file) VALUES ('\(id.uuidString)', 'm', 'r', 0, 'answered', 'f')")
        }
        let before = try test.state()
        for table in ["captures", "log_entries", "weighed", "corrections", "remote_answers", "remote_scores"] { #expect(before.rows[table]?.count == 2, "\(table)") }
        #expect(before.rows["notes"]?.count == 3)

        try run(["corpus", "remove", removed.uuidString, UUID().uuidString], on: test.corpus.folder)

        let after = try test.state()
        #expect(after.files.keys.allSatisfy { !$0.contains(removed.uuidString) })
        #expect(after.names("captures") == ["\(kept.uuidString).medatabundle"])
        #expect(after.names("notes").count == 4 && after.names("notes").contains("\(unlinked.uuidString).json"))
        for (table, rows) in after.rows {
            #expect(rows == before.rows[table]?.filter { !$0.contains(removed.uuidString) }, "\(table)")
        }
        #expect(after.rows["captures"]?.count == 1 && after.rows["notes"]?.count == 2)
    }

    // MARK: use

    @Test func useStoresWhatACaptureMayBeUsedFor() async throws {
        let phone = try TestPhone()
        let (first, second, other) = (try await phone.attempt(), try await phone.attempt(), try await phone.attempt())
        await phone.publish()
        let test = try TestCorpus()
        try test.pull(phone.container)
        #expect(try test.capture(first)?.use == nil)

        try run(["corpus", "use", first.uuidString, second.uuidString, UUID().uuidString, "training"], on: test.corpus.folder)
        #expect(try [first, second, other].map { try test.capture($0)?.use } == [.training, .training, nil])
        try run(["corpus", "use", first.uuidString, "evaluation"], on: test.corpus.folder)
        try run(["corpus", "use", second.uuidString, "none"], on: test.corpus.folder)
        #expect(try [first, second, other].map { try test.capture($0)?.use } == [.evaluation, nil, nil])

        // A later pull leaves it.
        try phone.weigh(TestFoods.weighed(first, carbohydrate: 30))
        await phone.publish()
        try test.pull(phone.container)
        #expect(try test.capture(first)?.use == .evaluation && test.capture(first)?.weighed == .complete)
    }

    @Test(arguments: [["training"], ["x", "training"], [UUID().uuidString], [UUID().uuidString, "validation"]])
    func useTakesAttemptsAndThenAUse(_ words: [String]) {
        #expect(throws: (any Error).self) { try Medata.parseAsRoot(["corpus", "use"] + words) }
    }
}
