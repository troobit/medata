import Foundation
import Records
import Testing
@testable import MedataTools
@testable import Training
import Voice

/// `medata notes report` (15.11, voice 7.3).
@MainActor
struct NotesReportTests {
    private func note(_ phone: TestPhone, _ screen: String, _ text: String, after seconds: Double = 0, attempt: UUID? = nil, screenshot: Bool = true) throws -> UUID {
        let link = attempt.map { Note.Link(attempt: $0, displayed: nil, statedCarbohydrate: nil) }
        let note = Note(createdAt: TestAttempt.takenAt + seconds, screen: screen, text: text, buildStamp: TestPhone.build, link: link)
        try phone.notes.save(note, screenshot: screenshot ? Data("a png".utf8) : nil)
        return note.id
    }

    @Test func notesOfNoAttemptAreListedByScreenInOrder() async throws {
        let phone = try TestPhone()
        let attempt = try await phone.attempt()
        let late = try note(phone, "Home", "The second\nof two lines", after: 60)
        let early = try note(phone, "Home", "The first")
        _ = try note(phone, "Capture/MealReview", "About a meal", attempt: attempt)
        _ = try note(phone, "Glucose", "No picture", after: 120, screenshot: false)
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        let notes = corpus.corpus.folder.path(percentEncoded: false) + "notes/"
        let folder = notes.replacing("//", with: "/")
        #expect(try NotesReport.text(of: corpus.corpus) == """
            # Spoken requests

            None.

            # Notes about no capture

            ## Glucose

            ### 2027-01-15T08:02:00Z

            No picture

            ## Home

            ### 2027-01-15T08:00:00Z

            The first

            Screenshot: \(folder)\(early).png

            ### 2027-01-15T08:01:00Z

            The second
            of two lines

            Screenshot: \(folder)\(late).png
            """)
    }

    @Test func theReportIsWrittenWhereItIsAsked() throws {
        let (corpus, folder) = (try TestCorpus(), try TemporaryFolder())
        let file = folder.url.appending(path: "notes.md")
        let command = try Medata.parseAsRoot(["notes", "report", "--corpus", corpus.corpus.folder.path(), "--out", file.path()])
        let report = try #require(command as? NotesReport)
        try report.run()
        #expect(try String(contentsOf: file, encoding: .utf8) == "# Spoken requests\n\nNone.\n\n# Notes about no capture\n\nNone.\n")
    }

    // MARK: Spoken requests

    /// The report's sections, each with the text of its requests.
    private func sections(_ corpus: Corpus) throws -> [(title: String, text: String)] {
        let spoken = try #require(try NotesReport.text(of: corpus).components(separatedBy: "\n\n# Notes about no capture").first)
        return spoken.components(separatedBy: "\n\n## ").dropFirst().map { section in
            let parts = section.split(separator: "\n\n", maxSplits: 1).map(String.init)
            return (parts[0], parts[1])
        }
    }

    private func examples(in text: String) throws -> [RequestCatalogue.Example] {
        try text.components(separatedBy: "```json\n").dropFirst().map { block in
            try JSONDecoder().decode(RequestCatalogue.Example.self, from: Data(try #require(block.components(separatedBy: "\n```").first).utf8))
        }
    }

    @Test func whatWentWrongIsListedFirstAndEachIsAnExample() async throws {
        let phone = try TestPhone()
        try phone.dose(4)
        let changed = try phone.dose(5, after: 60)
        let undone = try phone.dose(6, after: 120)
        for (outcome, missing) in [(SpokenRequestRecord.Outcome.abandoned, "kind"), (.failed, nil)] {
            phone.spoken.keep(SpokenRequestRecord(
                at: TestAttempt.takenAt, route: .siri, request: "dose", received: ["units": .number(7)], missing: missing, outcome: outcome
            ))
        }
        if case .event(let event) = changed.record {
            try phone.database.write { try $0.execute(sql: "UPDATE event SET value = 15 WHERE id = ?", arguments: [event.uuidString]) }
        }
        try phone.undo(undone)
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        let sections = try sections(corpus.corpus)
        #expect(sections.map(\.title) == ["Undone", "Changed", "Failed", "Abandoned", "Recorded"])
        let units = try sections.map { try examples(in: $0.text).map(\.expect["units"]) }
        #expect(units == [[.number(6)], [.number(5)], [.number(7)], [.number(7)], [.number(4)]])
        #expect(try examples(in: sections[3].text).map(\.asks) == ["kind"])
        #expect(sections[1].text == """
            ### dose, 2027-01-15T08:01:00Z

            ```json
            {"expect":{"kind":"bolus","units":5},"say":""}
            ```

            - From: siri
            - Said back: 5 units bolus, 08:00
            - Recorded: 5 bolus, 2027-01-15T08:01:00Z
            - Now: 15 bolus, 2027-01-15T08:01:00Z
            """)
        #expect(!sections[4].text.contains("Now:"))
    }

    /// The kind and the time are compared too, and a reading as an event is.
    @Test(arguments: ["kind = 'basal'", "time = time - 60000", "detail = '{}'"]) func aChangeIsOneOfValueKindOrTime(_ change: String) async throws {
        let phone = try TestPhone()
        try phone.dose()
        try phone.database.write { try $0.execute(sql: "UPDATE event SET \(change)") }
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)
        #expect(try sections(corpus.corpus).map(\.title) == [change.hasPrefix("detail") ? "Recorded" : "Changed"])
    }

    @Test func aChangedReadingIsFound() async throws {
        let phone = try TestPhone()
        let reading = try #require(try phone.database.write { db in
            try phone.database.log.insert([ReadingDraft(time: TestAttempt.takenAt, value: 6.4, kind: "bgl", mark: "manual")], in: db)
        }.first)
        phone.spoken.keep(SpokenRequestRecord(
            at: TestAttempt.takenAt, route: .siri, request: "glucose", received: ["value": .number(6.4)],
            recorded: .init(value: 6.4, kind: "bgl", time: TestAttempt.takenAt), record: .reading(reading.seq), outcome: .recorded
        ))
        try phone.database.write { try $0.execute(sql: "UPDATE reading SET value = 4.6") }
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)
        let section = try #require(try sections(corpus.corpus).first)
        #expect(section.title == "Changed" && section.text.contains("- Now: 4.6 bgl"))
    }

    /// Dictated words are the example's sentence. A time is given as the example files give it.
    @Test func wordsAreSaidATimeIsMinutesAndTheFoodMatchedIsShown() async throws {
        let phone = try TestPhone()
        let (at, ate) = (TestAttempt.takenAt, TestAttempt.takenAt - 20 * 60)
        phone.spoken.keep(SpokenRequestRecord(
            at: at, route: .dictation, request: "food", received: ["text": .string("I had a \"muffin\"")], outcome: .failed
        ))
        phone.spoken.keep(SpokenRequestRecord(
            at: at + 1, route: .siri, request: "food", received: ["food": .string("a muffin"), "time": .string("twenty minutes ago")],
            matched: .init(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 100, isStated: false),
            recorded: .init(value: 48, kind: nil, time: ate), outcome: .undone
        ))
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        let sections = try sections(corpus.corpus)
        let (undone, failed) = (try #require(sections.first), try #require(sections.last))
        #expect(try examples(in: undone.text).first?.expect == ["food": .string("a muffin"), "time": .string("-20 min")])
        #expect(undone.text.contains("- Matched: Muffin, 100 g (usual serving), CoFID 2021"))
        #expect(undone.text.contains("- Time said: twenty minutes ago"))
        #expect(undone.text.contains("- Recorded: 48, 2027-01-15T07:40:00Z"))
        #expect(try examples(in: failed.text).first?.say == "I had a \"muffin\"")
        #expect(try examples(in: failed.text).first?.expect == [:])
    }
}
