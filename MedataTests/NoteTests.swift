import Estimation
import Foundation
import MedataKit
@testable import Medata
import Navigation
import Platform
import SwiftUI
import Synchronization
import Testing
import Tokens
import Training
import UIKit

/// The note sheet's model, its dictation, the page a note is raised from and its screenshot (training section 10).
@MainActor
struct NoteTests {
    /// Dictates `first` once listening, and `last` as the microphone closes.
    private actor FakeTranscriber: Transcriber {
        nonisolated let denied: DictationObstacle?
        private let obstacle: DictationObstacle?
        private let (first, last): (String, String)
        private let (stopped, stopping) = AsyncStream.makeStream(of: Never.self)

        init(_ first: String = "", last: String = "", obstacle: DictationObstacle? = nil, denied: DictationObstacle? = nil) {
            (self.first, self.last, self.obstacle, self.denied) = (first, last, obstacle, denied)
        }

        func transcribe(listening: @MainActor @Sendable () -> Void, heard: @MainActor @Sendable (String) -> Void) async throws {
            if let obstacle { throw obstacle }
            await listening()
            await heard(first)
            for await _ in stopped {}
            try Task.checkCancellation()
            await heard(last)
        }

        func stop() { stopping.finish() }
    }

    private struct Timeout: Error {}

    private let directory = FileManager.default.temporaryDirectory.appending(path: "NoteTests-\(UUID())")
    private let store: NoteStore
    private var folder: URL { directory.appending(path: "developer") }

    init() throws {
        store = NoteStore(storage: try Storage(directory: directory, schema: Schema.all))
    }

    private func note(
        _ link: Note.Link? = nil, screenshot: UIImage? = nil, transcriber: FakeTranscriber = FakeTranscriber(), log: Log = Log(category: "training")
    ) -> NoteModel {
        let raised = NoteModel.Raised(at: Date(timeIntervalSince1970: 1_800_000_000), screen: "Graph", link: link, screenshot: screenshot)
        return NoteModel(raised: raised, store: store, transcriber: transcriber, log: log)
    }

    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "notes").path)) ?? []).sorted()
    }

    private func saved() throws -> Note {
        let name = try #require(files().first { $0.hasSuffix(".json") })
        return try Note(json: Data(contentsOf: folder.appending(path: "notes/\(name)")))
    }

    private func wait(for what: Comment, until holds: () -> Bool) async throws {
        for _ in 0..<500 {
            if holds() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("timed out waiting for \(what)")
        throw Timeout()
    }

    // MARK: saving

    @Test func aNoteHoldsWhatTheTapReadAndTheTextAsEntered() async throws {
        let note = note()
        note.text = " Rice  outlined twice\n"
        try await note.save()
        let saved = try saved()
        #expect(saved.text == " Rice  outlined twice\n")
        #expect(saved.screen == "Graph")
        #expect(saved.createdAt == note.raised.at)
        #expect(saved.buildStamp == BuildInfo.stamp)
        #expect(saved.link == nil)
    }

    @Test func aSaveThatFailsKeepsTheTextAndSaysSoAndCanBeMadeAgain() async throws {
        // A file where the notes' folder belongs.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let notes = folder.appending(path: "notes")
        try Data().write(to: notes)
        let (note, action) = (note(), SaveAction())
        note.text = "Naan missed"
        var closed = false
        await action.run(note.save) {} dismiss: { closed = true }
        #expect(action.failed)
        #expect(!closed)
        #expect(note.text == "Naan missed")

        try FileManager.default.removeItem(at: notes)
        await action.run(note.save) {} dismiss: { closed = true }
        #expect(!action.failed)
        #expect(closed)
        #expect(try saved().text == "Naan missed")
    }

    // MARK: what it is about

    @Test func aNoteOnAMealKeepsTheMealTheEstimateAsShownAndTheCarbohydrateStated() async throws {
        let meal = UUID()
        let displayed = Note.Displayed(total: 61.5, foods: [.init(name: "Dal", grams: 220, carbohydrate: 31)])
        let note = note(Note.Link(attempt: meal, displayed: displayed))
        [4, 7].forEach { note.stated.type($0) }
        try await note.save()
        #expect(try saved().link == Note.Link(attempt: meal, displayed: displayed, statedCarbohydrate: 47))
    }

    @Test func theCarbohydrateStatedIsOptionalAndFromNoneTo999() async throws {
        let note = note(Note.Link(refusal: .reason(.noScale)))
        [9, 9, 9, 9].forEach { note.stated.type($0) }
        #expect(note.stated.scaled == 999)
        (0..<3).forEach { _ in note.stated.delete() }
        note.stated.type(0)
        #expect(note.stated.scaled == 0)
        note.stated.delete()
        try await note.save()
        #expect(try saved().link == Note.Link(refusal: .reason(.noScale)))
    }

    /// With the corrections made so far, and without what was removed.
    @Test func theEstimateIsKeptAsThePageShowsIt() async throws {
        let model = try capture()
        try await refuseOrReview(model)
        guard case .review(let draft) = model.flow.state else { throw Timeout() }
        let foods = try #require(AppModels.foodDatabase)
        let editor = MealEditor(estimate: draft.estimate, corrections: draft.corrections, database: foods)
        let row = try #require(editor.state.rows.first)
        try editor.apply([Correction(change: .amount(row: row.number, grams: 80))])
        let shown = Note.Displayed(editor.state)
        #expect(shown.foods.first?.name == row.name)
        #expect(shown.foods.first?.grams == 80)
        #expect(shown.total == editor.state.totals.carbohydrate)
        #expect(shown.foods.map(\.carbohydrate) == [shown.total])
        try editor.apply([Correction(change: .remove(row: row.number))])
        #expect(Note.Displayed(editor.state) == Note.Displayed(total: nil, foods: []))
    }

    @Test func aFoodOnTwoRowsIsOnceInTheNoteWithTheSumMergedAndSplit() throws {
        let database = try #require(AppModels.foodDatabase)
        let changes = [Change.food(row: 2, to: .listed("white_rice"), from: .allFoods), .amount(row: 1, grams: 80), .amount(row: 2, grams: 40)]
        for further in [[], [Change.split(rows: [1, 2])]] {
            let state = MealState(
                estimate: .fixture(["white_rice", "chicken", "pasta"], database: database),
                corrections: (changes + further).map { Correction(change: $0) }, database: database
            )
            let shown = Note.Displayed(state)
            #expect(shown.foods.map(\.name) == ["White rice", "Pasta"] && shown.foods.map(\.grams) == [120, 80])
            #expect(shown.total == state.totals.carbohydrate)
        }
    }

    private func capture(refusing refusal: RefusalReason? = nil) throws -> CaptureModel {
        let defaults = try #require(UserDefaults(suiteName: "notes-\(UUID().uuidString)"))
        let developerMode = DeveloperMode(defaults: defaults)
        developerMode.isOn = true
        let step = DebugCapture.Volume(refusal: refusal)
        var services = CaptureServices(
            models: StubModels(), foodDatabase: AppModels.foodDatabase, order: .default, developerMode: developerMode,
            volume: { step.over(StandardVolume(models: $0, order: .default, wait: $1)) }, defaults: defaults,
            makeSource: { FixedFrameSource() }
        )
        services.camera = .fixed(true)
        let model = CaptureModel(services: services)
        model.sceneActive(true)
        return model
    }

    private func refuseOrReview(_ model: CaptureModel) async throws {
        await model.appeared()
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        try await wait(for: "the result") {
            switch model.flow.state {
            case .review, .refused: true
            default: false
            }
        }
    }

    /// The attempt where the estimator refused it, and the reason where it never ran, also after one that did.
    @Test func aRefusalIsKnownByItsAttemptOrByItsReason() async throws {
        let model = try capture(refusing: .noSurface)
        #expect(model.noteContext == nil)
        try await refuseOrReview(model)
        let attempt = try #require(model.logEntry?.attempt)
        #expect(model.noteContext == Note.Link(attempt: attempt, displayed: nil))

        model.retry()
        #expect(model.noteContext == nil)
        try await wait(for: "the shutter") { model.shutterEnabled }
        model.shutterTapped()
        model.send(.photoFailed(kind: "no frame"))
        #expect(model.noteContext == Note.Link(refusal: .error(kind: "no frame")))
    }

    // MARK: dictation

    @Test func dictatedTextJoinsTheFieldAndStaysEditable() async throws {
        let note = note(transcriber: FakeTranscriber("the naan is", last: "missing."))
        note.text = "Photo 2:"
        note.dictate()
        try await wait(for: "the first words") { note.text == "Photo 2: the naan is" }
        #expect(note.dictation.state == .listening)
        note.text = "Photo 2: the bread is "
        // `Save` while listening: the last words are in the note.
        try await note.save()
        #expect(note.dictation.state == .idle)
        #expect(try saved().text == "Photo 2: the bread is missing.")
        // No audio is kept, nor anything else (10.4).
        #expect(files().count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes"])
    }

    @Test func dictationCanBeUsedAgainOnceStopped() async throws {
        let note = note(transcriber: FakeTranscriber("One.", last: "Two."))
        note.dictate()
        try await wait(for: "the first words") { note.text == "One." }
        await note.dictation.finish()
        #expect(note.text == "One. Two.")
        note.dictate()
        try await wait(for: "dictation again") { note.text == "One. Two. One. Two." }
    }

    @Test func closingTheSheetDropsWhatWasNotHeard() async throws {
        let note = note(transcriber: FakeTranscriber("One.", last: "Two."))
        note.dictate()
        try await wait(for: "the first words") { note.text == "One." }
        note.dictation.cancel()
        try await wait(for: "the microphone to close") { note.dictation.state == .idle }
        #expect(note.text == "One.")
    }

    @Test(arguments: [
        (DictationObstacle.microphoneDenied, "Microphone access denied", true), (.speechDenied, "Speech access denied", true),
        (.languageMissing, "Speech language not downloaded", false), (.noLanguage, "No supported speech language", false),
    ])
    func whereThereIsNoDictationTheSheetSaysWhyAndTypingWorks(obstacle: DictationObstacle, line: String, opensSettings: Bool) async throws {
        let note = note(transcriber: FakeTranscriber(obstacle: obstacle))
        #expect(note.dictation.state == .idle)
        note.dictate()
        try await wait(for: "the notice") { note.dictation.state == .unavailable(obstacle) }
        let notice = PermissionNotice.notice(for: obstacle.access, receivedData: false, deniedLine: obstacle.line, noDataLine: obstacle.line)
        #expect(notice == PermissionNotice.Notice(line: line, opensSettings: opensSettings))
        note.text = "Typed"
        try await note.save()
        #expect(try saved().text == "Typed")
    }

    @Test func accessDeniedEarlierIsSaidAtOnce() {
        #expect(note(transcriber: FakeTranscriber(denied: .speechDenied)).dictation.state == .unavailable(.speechDenied))
    }

    // MARK: the screenshot

    private var scene: UIWindowScene {
        get throws { try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first) }
    }

    /// A window over the test's app: the capture page's ground with a white square in its middle, as its controls are.
    private func page() async throws -> UIWindow {
        let window = UIWindow(windowScene: try scene)
        window.rootViewController = UIHostingController(rootView: ZStack {
            Color.captureBackground.ignoresSafeArea()
            Color.captureChromeText.frame(width: 60, height: 60)
        }.ignoresSafeArea())
        window.makeKeyAndVisible()
        let middle = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        try await wait(for: "the page") { NoteScreenshot.take(of: window, camera: nil).map { pixel(of: $0, at: middle) } == [255, 255, 255] }
        return window
    }

    private func pixel(of image: UIImage, at point: CGPoint) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context, let picture = image.cgImage else { return [] }
        // The context's origin is at the bottom left.
        let origin = CGPoint(x: -point.x * image.scale, y: point.y * image.scale - CGFloat(picture.height))
        context.draw(picture, in: CGRect(origin: origin, size: CGSize(width: picture.width, height: picture.height)))
        return Array(bytes.prefix(3))
    }

    @Test func theCamerasImageIsDrawnBeneathThePage() async throws {
        let window = try await page()
        defer { window.isHidden = true }
        let camera = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            context.cgContext.setFillColor(red: 0, green: 0.6, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let picture = try #require(NoteScreenshot.take(of: window, camera: camera))
        #expect(picture.size == window.bounds.size)
        #expect(pixel(of: picture, at: CGPoint(x: window.bounds.midX, y: window.bounds.midY)) == [255, 255, 255])
        for corner in [CGPoint(x: 5, y: 5), CGPoint(x: window.bounds.maxX - 5, y: window.bounds.maxY - 5)] {
            #expect(pixel(of: picture, at: corner) == [0, 153, 0], "the camera fills the window")
        }
    }

    @Test func aScreenThatCannotBeDrawnLeavesTheNoteWithoutAScreenshot() async throws {
        #expect(NoteScreenshot.take(of: UIView(frame: .zero), camera: nil) == nil)
        let lines = Mutex<[String]>([])
        let note = note(screenshot: nil, log: Log(category: "training") { _, line in lines.withLock { $0.append(line) } })
        note.text = "Kept"
        try await note.save()
        #expect(try saved().screenshot == nil)
        #expect(files().count == 1)
        #expect(lines.withLock { $0 } == ["event=note.screenshot_failed"])
    }

    /// The tap reads the screen and draws it, and only then shows the sheet, over a window it leaves as it was.
    @Test func theTapReadsTheScreenThenOpensTheSheetOverIt() async throws {
        let window = try await page()
        defer { window.isHidden = true }
        let (router, notes, entry, home) = (AppRouter(), NoteWindow(), UUID(), UUID())
        router.open(.entry(.insulin))
        notes.show(in: try scene, router: router, store: store)
        defer { notes.hide() }
        #expect(window.isKeyWindow, "the affordance takes no keyboard")
        let middle = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        let overlay = try #require(try scene.windows.last { $0 !== window && $0.windowLevel > .normal && !$0.isHidden })
        #expect(overlay.hitTest(middle, with: nil) == nil, "touches pass through")

        notes.screens.appeared(home, .init(path: "Home"))
        notes.screens.appeared(entry, .init(path: "Entry/insulin"))
        notes.screens.changed(entry, to: .init(path: "Entry/glucose"))
        notes.raise(router: router, store: store)
        let note = try #require(notes.note)
        notes.screens.disappeared(entry)
        #expect(note.raised.screen == "Entry/glucose")
        #expect(notes.screens.topmost?.path == "Home")
        let picture = try #require(note.raised.screenshot)
        #expect(pixel(of: picture, at: middle) == [255, 255, 255])
        // Where the affordance is, and where the sheet comes up.
        #expect(pixel(of: picture, at: CGPoint(x: 30, y: window.bounds.height / 3)) == [0, 0, 0])
        #expect(pixel(of: picture, at: CGPoint(x: middle.x, y: window.bounds.maxY - 100)) == [0, 0, 0])

        #expect(router.surfaces == [.entry(.insulin), .pageSheet("Note")])
        router.open(.capture)
        #expect(router.pending == .capture, "a link waits for the sheet")
        #expect(router.dismissing == nil)
        try await wait(for: "the sheet") { overlay.isKeyWindow && overlay.rootViewController?.presentedViewController?.isBeingPresented == false }
        #expect(window.accessibilityElementsHidden)

        overlay.rootViewController?.dismiss(animated: false)
        try await wait(for: "the sheet to close") { notes.note == nil }
        #expect(window.isKeyWindow, "the app's window has the keyboard again")
        #expect(!window.accessibilityElementsHidden)
        #expect(!router.surfaces.contains(.pageSheet("Note")))
        #expect(router.dismissing == .entry(.insulin), "the link that waited goes on")
    }
}
