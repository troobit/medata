import Foundation
import GRDB
import Records
import Testing
import Voice
@testable import MedataTools
@testable import Training

/// `medata notes report` (voice 7.3; training 15.11).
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

    // MARK: Spoken requests

    /// Six requests: one undone, one whose dose was changed in Records, one failed, one abandoned, and two
    /// recorded and left alone, of which the second is a food.
    private func spoken(_ phone: TestPhone) throws {
        let at = TestPhone.spokenAt
        try phone.speakDose(4, at: at)
        let undone = try phone.speakDose(5, at: at + 60, route: .dictation)
        let changed = try phone.speakDose(6, at: at + 120)
        phone.keep(SpokenRequestRecord(
            at: at + 180, route: .siri, request: "dose", received: ["units": .number(70), "kind": .string("bolus")], outcome: .failed,
            buildStamp: TestPhone.build
        ))
        phone.keep(SpokenRequestRecord(
            at: at + 240, route: .siri, request: "dose", received: ["units": .number(4)], missing: "kind", outcome: .abandoned,
            buildStamp: TestPhone.build
        ))
        let muffin = try phone.database.write {
            try phone.database.log.insert(EventDraft(type: .intake, time: at + 300, value: 76, mark: "manual"), in: $0)
        }
        phone.keep(SpokenRequestRecord(
            at: at + 300, route: .siri, request: "food", received: ["food": .string("160 grams of muffin"), "time": .string("just now")],
            matched: .init(food: "Muffin", source: "CoFID 2021", sourceKind: "table", grams: 160, amountSaid: true),
            recorded: .init(value: 76, kind: nil, time: at + 300), line: "Muffin, 160 g: 76 g carbohydrate, CoFID 2021", record: .event(muffin.id),
            outcome: .recorded, buildStamp: TestPhone.build
        ))

        phone.spoken.markUndone(try #require(undone.record))
        guard case .event(let id) = undone.record, case .event(let edited) = changed.record else { return }
        try phone.database.deleteEvent(id)
        try phone.database.write { db in
            try db.execute(sql: "UPDATE event SET value = 8, kind = 'basal' WHERE id = ?", arguments: [edited.uuidString])
        }
    }

    @Test func theReportBeginsWithTheSpokenRequestsUndoneAndChangedFirst() async throws {
        let phone = try TestPhone()
        try spoken(phone)
        _ = try note(phone, "Home", "A note", screenshot: false)
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        #expect(try NotesReport.text(of: corpus.corpus) == """
            # Spoken requests

            ## Undone or changed

            ### 2027-01-15T08:01:00Z, dose by dictation: undone

            ```json
            {"expect":{},"say":"add 5 units bolus"}
            ```

            Recorded: 5, bolus, 2027-01-15T08:01:00Z
            Said: 5 units bolus, 08:00

            ### 2027-01-15T08:02:00Z, dose by siri: changed

            ```json
            {"expect":{"kind":"bolus","units":6},"say":""}
            ```

            Recorded: 6, bolus, 2027-01-15T08:02:00Z
            Said: 6 units bolus, 08:00
            Now: 8, basal, 2027-01-15T08:02:00Z

            ## Failed or abandoned

            ### 2027-01-15T08:03:00Z, dose by siri: failed

            ```json
            {"expect":{"kind":"bolus","units":70},"say":""}
            ```

            Nothing was recorded.

            ### 2027-01-15T08:04:00Z, dose by siri: abandoned

            ```json
            {"asks":"kind","expect":{"units":4},"say":""}
            ```

            Nothing was recorded.

            ## Recorded

            ### 2027-01-15T08:00:00Z, dose by siri: recorded

            ```json
            {"expect":{"kind":"bolus","units":4},"say":""}
            ```

            Recorded: 4, bolus, 2027-01-15T08:00:00Z
            Said: 4 units bolus, 08:00
            Now: 4, bolus, 2027-01-15T08:00:00Z

            ### 2027-01-15T08:05:00Z, food by siri: recorded

            ```json
            {"expect":{"food":"160 grams of muffin","time":"just now"},"say":""}
            ```

            Matched: Muffin, 160 g said, CoFID 2021 (table)
            Recorded: 76, 2027-01-15T08:05:00Z
            Said: Muffin, 160 g: 76 g carbohydrate, CoFID 2021
            Now: 76, 2027-01-15T08:05:00Z

            # Notes about no capture

            ## Home

            ### 2027-01-15T08:00:00Z

            A note
            """)
    }

    @Test func eachEntrysPrintedFormDecodesAsAnExampleOfTheDescription() async throws {
        let phone = try TestPhone()
        try spoken(phone)
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        let text = try NotesReport.text(of: corpus.corpus)
        let printed = text.matches(of: /```json\n(.+)\n```/).map { String($0.1) }
        #expect(printed.count == 6)
        let examples = try printed.map { try JSONDecoder().decode(RequestCatalogue.Example.self, from: Data($0.utf8)) }
        #expect(examples.map(\.say).filter { !$0.isEmpty } == ["add 5 units bolus"])
        #expect(examples.compactMap(\.asks) == ["kind"])
        #expect(examples.contains { $0.expect == ["units": .number(6), "kind": .string("bolus")] })
    }

    /// A time kept to the second is the stored time, which has its milliseconds.
    @Test func aRecordWhoseTimeDiffersByLessThanASecondIsNotChanged() async throws {
        let phone = try TestPhone()
        let dose = try phone.speakDose(4, at: TestPhone.spokenAt + 0.6)
        let moved = try phone.speakDose(6, at: TestPhone.spokenAt + 60)
        guard case .event(let id) = moved.record else { return }
        try phone.database.write { db in
            try db.execute(sql: "UPDATE event SET time = time - 600000 WHERE id = ?", arguments: [id.uuidString])
        }
        await phone.publish()
        let corpus = try TestCorpus()
        try corpus.pull(phone.container)

        let text = try NotesReport.text(of: corpus.corpus)
        #expect(text.contains("dose by siri: changed") && text.contains("Now: 6, bolus, 2027-01-15T07:51:00Z"))
        #expect(text.contains("## Recorded\n\n### \(dose.at.formatted(.iso8601)), dose by siri: recorded"))
    }

    @Test func theReportIsWrittenWhereItIsAsked() throws {
        let (corpus, folder) = (try TestCorpus(), try TemporaryFolder())
        let file = folder.url.appending(path: "notes.md")
        let command = try Medata.parseAsRoot(["notes", "report", "--corpus", corpus.corpus.folder.path(), "--out", file.path()])
        let report = try #require(command as? NotesReport)
        try report.run()
        #expect(try String(contentsOf: file, encoding: .utf8) == "# Spoken requests\n\nNone.\n\n# Notes about no capture\n\nNone.\n")
    }
}
