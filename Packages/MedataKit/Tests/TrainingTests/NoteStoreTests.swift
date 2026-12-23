import CryptoKit
import Foundation
import Platform
import Testing
@testable import Estimation
@testable import Training

/// `Note` and `NoteStore` (training 10.7 to 10.9; training design, Note).
struct NoteStoreTests {
    private let database: TrainingDatabase
    private let store: NoteStore
    private let attempt = UUID()
    private let screenshot = Data("a png".utf8)

    init() throws {
        database = try TrainingDatabase()
        store = NoteStore(storage: database.storage, log: database.training)
    }

    private var folder: URL { database.directory.appending(path: "developer/notes", directoryHint: .isDirectory) }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func note(_ link: Note.Link? = nil) -> Note {
        Note(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000), screen: "Capture/MealReview", text: " Rice is\nnot rice, 3/4 \"at most\" ",
            buildStamp: "abc1234-20261224-101500", link: link
        )
    }

    private var full: Note.Link {
        Note.Link(
            attempt: attempt,
            displayed: Note.Displayed(total: 62, foods: [
                .init(name: "White rice", grams: 180, carbohydrate: 31), .init(name: "Unknown food", grams: nil, carbohydrate: nil),
            ]),
            statedCarbohydrate: 55
        )
    }

    // MARK: saving

    @Test func aSavedNoteDecodesWithEveryMember() throws {
        let note = note(full)
        try store.save(note, screenshot: screenshot)

        #expect(files() == ["\(note.id.uuidString).json", "\(note.id.uuidString).png"])
        #expect(try Data(contentsOf: folder.appending(path: "\(note.id.uuidString).png")) == screenshot)
        let read = try Note(json: Data(contentsOf: folder.appending(path: "\(note.id.uuidString).json")))
        #expect(read.id == note.id && read.createdAt == note.createdAt && read.screen == "Capture/MealReview")
        #expect(read.text == note.text && read.buildStamp == note.buildStamp && read.link == full)
        let hash = SHA256.hash(data: screenshot).map { String(format: "%02x", $0) }.joined()
        #expect(read.screenshot == Note.Screenshot(file: "\(note.id.uuidString).png", sha256: hash))
    }

    /// The names the Mac's tools read (training design, Note).
    @Test func theFileIsTheJSONOfTheDesign() throws {
        let note = note(full)
        try store.save(note, screenshot: screenshot)
        let data = try Data(contentsOf: folder.appending(path: "\(note.id.uuidString).json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "createdAt", "screen", "text", "buildStamp", "screenshot", "link"])
        #expect(object["createdAt"] as? String == "2027-01-15T08:00:00Z")
        let link = try #require(object["link"] as? [String: Any])
        #expect(link["attempt"] as? String == attempt.uuidString && link["statedCarbohydrate"] as? Int == 55)
        let displayed = try #require(link["displayed"] as? [String: Any])
        #expect(displayed["total"] as? Double == 62 && (displayed["foods"] as? [Any])?.count == 2)
    }

    @Test func aNoteRaisedElsewhereHasNoLinkAndOneWithoutAScreenshotHasNone() throws {
        let note = note()
        try store.save(note, screenshot: nil)
        let data = try Data(contentsOf: folder.appending(path: "\(note.id.uuidString).json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["link"] == nil && object["screenshot"] == nil)
        #expect(files() == ["\(note.id.uuidString).json"])
    }

    @Test(arguments: [
        (Refusal.reason(.tooTilted), "tooTilted"), (.reason(.trackingLost), "trackingLost"), (.error(kind: "photo"), "photo"), (.error(kind: nil), "error"),
    ])
    func aLinkHoldsTheAttemptOrTheReasonOfARefusalThatHasNone(refusal: Refusal, reason: String) throws {
        let refused = Note.Link(refusal: refusal, statedCarbohydrate: 0)
        #expect(refused.attempt == nil && refused.refusalReason == reason && refused.displayed == nil)
        #expect(full.attempt == attempt && full.refusalReason == nil)

        let note = note(refused)
        try store.save(note, screenshot: nil)
        #expect(try store.notes().map(\.link) == [refused])
    }

    // MARK: failures

    @Test func aNoteThatCannotBeWrittenThrowsAndLeavesNoScreenshot() throws {
        let note = note()
        // A folder stands where the note's file is to go.
        try FileManager.default.createDirectory(at: folder.appending(path: "\(note.id.uuidString).json/x"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try store.save(note, screenshot: screenshot) }
        #expect(files() == ["\(note.id.uuidString).json"])
    }

    @Test func whereTheFolderCannotBeMadeSavingThrows() throws {
        try Data().write(to: folder)
        #expect(throws: (any Error).self) { try store.save(note(), screenshot: nil) }
    }

    // MARK: launch

    @Test func atLaunchAScreenshotWithNoNoteIsRemovedAndEveryNoteStays() throws {
        let (kept, bare) = (note(), note())
        try store.save(kept, screenshot: screenshot)
        try store.save(bare, screenshot: nil)
        let names = files()
        try screenshot.write(to: folder.appending(path: "\(UUID().uuidString).png"))
        try Data("partial".utf8).write(to: folder.appending(path: ".dat.nosync1234"))
        store.cleanUp()
        #expect(files() == names)
        #expect(database.lines.all == [])
    }

    /// Its meal was deleted, and the app ended before the note was removed with it.
    @Test func atLaunchANoteWhoseAttemptHasNeitherAMealNorALogRowIsRemoved() throws {
        let record = TestAttempt.record()
        let meal = UUID()
        try database.insertEvent(meal)
        try database.write { try database.entries.insert(EstimationLogEntry(attempt: record, remote: nil, bundle: .off), in: $0) }
        let kept = [
            note(), note(Note.Link(refusal: .reason(.tooTilted))), note(Note.Link(attempt: meal, displayed: nil)),
            note(Note.Link(attempt: record.input.attempt, displayed: nil)),
        ]
        for note in kept + [note(full)] { try store.save(note, screenshot: screenshot) }

        store.cleanUp()

        #expect(Set(try store.notes().map(\.id)) == Set(kept.map(\.id)))
        #expect(files().count == 2 * kept.count)
    }

    @Test func aFirstLaunchHasNothingToCleanUp() {
        store.cleanUp()
        #expect(database.lines.all == [])
    }
}
