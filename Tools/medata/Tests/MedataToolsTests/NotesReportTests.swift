import Foundation
import Testing
@testable import MedataTools
@testable import Training

/// `medata notes report` (15.11).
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
        #expect(try String(contentsOf: file, encoding: .utf8) == "# Notes about no capture\n\nNone.\n")
    }
}
