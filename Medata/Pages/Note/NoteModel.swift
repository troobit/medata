import Estimation
import Foundation
import Observation
import Platform
import Records
import Training
import UIKit

/// A note being written: what the affordance's tap read of the screen, and what the developer adds (training 10).
@Observable final class NoteModel {
    /// The screen as the tap found it.
    struct Raised {
        var at: Date
        /// The page's path in the inventory.
        var screen: String
        /// What the note is about, where it was raised on a meal or a capture refusal.
        var link: Note.Link?
        var screenshot: UIImage?
    }

    var text = ""
    /// The carbohydrate the developer says the meal had, in whole grams.
    var stated = NumberEntry(decimals: 0, maximum: 999)
    let raised: Raised
    let dictation: Dictation

    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let log: Log

    init(raised: Raised, store: NoteStore, transcriber: any Transcriber = SpeechTranscription(), log: Log = Log(category: "training")) {
        self.raised = raised
        self.store = store
        self.log = log
        dictation = Dictation(transcriber: transcriber)
    }

    /// Dictated text joins what the field holds, as text like any other (10.3).
    func dictate() {
        dictation.start { [weak self] heard in self?.append(heard) }
    }

    /// Saves the note once the last words dictated are in it. A throw leaves the text as it is (10.9).
    func save() async throws {
        await dictation.finish()
        var link = raised.link
        link?.statedCarbohydrate = stated.scaled
        let note = Note(createdAt: raised.at, screen: raised.screen, text: text, buildStamp: BuildInfo.stamp, link: link)
        try await Self.write(note, raised.screenshot, to: store, log: log)
    }

    /// The image is encoded and both files written off the main actor. A note whose screen could not
    /// be drawn is saved without its screenshot (10.2).
    @concurrent private static func write(_ note: Note, _ screenshot: UIImage?, to store: NoteStore, log: Log) async throws {
        let image = screenshot?.pngData()
        if image == nil { log.error("note.screenshot_failed") }
        try store.save(note, screenshot: image)
    }

    private func append(_ heard: String) {
        let joins = text.isEmpty || text.last?.isWhitespace == true || heard.first?.isWhitespace == true
        text += joins ? heard : " \(heard)"
    }
}

extension Note.Displayed {
    /// The estimate as the meal's page shows it: the corrections made so far, and none of the foods removed.
    init(_ state: MealState) {
        self.init(total: state.totals.carbohydrate, foods: state.rows.filter { !$0.removed }.map {
            Food(name: $0.name, grams: state.amount(of: $0), carbohydrate: state.carbohydrate(of: $0))
        })
    }
}
