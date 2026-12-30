import AppIntents
import Records
import SwiftUI
import Voice

// The card Siri shows beside what it says of a record, and the three intents behind its buttons (voice 5.1, 9.1).
// None is a tool and none is discoverable: they appear nowhere but on the card. Each names its record as text,
// since the system keeps an intent's values, and each button's work is a static `run` the tests call.

extension RecordRef {
    /// `event:<identity>` or `reading:<seq>`: a record's reference as an intent holds it.
    nonisolated var text: String {
        switch self {
        case .event(let id): "event:\(id.uuidString)"
        case .reading(let seq): "reading:\(seq)"
        }
    }

    nonisolated init?(text: String) {
        let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.last) {
        case ("event", let id?) where parts.count == 2: self.init(UUID(uuidString: id).map(RecordRef.event))
        case ("reading", let seq?) where parts.count == 2: self.init(Int64(seq).map(RecordRef.reading))
        default: return nil
        }
    }

    private nonisolated init?(_ ref: RecordRef?) {
        guard let ref else { return nil }
        self = ref
    }
}

/// The card of one record. The system runs it for a recording tool's result, and again after one of its buttons.
struct RecordCardIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Record"
    static let isDiscoverable = false

    @Parameter(title: "Record")
    var record: String
    /// What was said of the record as it was written, which for a food names its source.
    @Parameter(title: "Line")
    var line: String?

    @Dependency private var voice: VoiceServices

    init() {}

    init(_ recorded: Recorded) {
        record = recorded.ref.text
        line = recorded.line
    }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: RecordCard(content: await RecordCard.Content(of: RecordRef(text: record), said: line, through: voice)))
    }
}

/// `Undo` on the card: removes that record, as a swipe in Records does (5.1).
struct UndoRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo"
    static let isDiscoverable = false

    @Parameter(title: "Record")
    var record: String

    @Dependency private var voice: VoiceServices

    init() {}

    init(record: RecordRef) {
        self.record = record.text
    }

    /// Whether the record was there to remove. A deletion that throws leaves it, and the card still shows it.
    @discardableResult
    static func run(_ ref: RecordRef, through voice: VoiceServices) async -> Bool {
        (try? await voice.undo(ref)) != nil
    }

    func perform() async throws -> some IntentResult {
        if let ref = RecordRef(text: record) {
            await Self.run(ref, through: voice)
        }
        RecordCardIntent.reload()
        return .result()
    }
}

/// `Adjust` on the card: opens the app on the Records page's editor of that record (5.1).
struct AdjustRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Adjust"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Record")
    var record: String

    @Dependency private var voice: VoiceServices

    init() {}

    init(record: RecordRef) {
        self.record = record.text
    }

    @MainActor
    static func run(_ ref: RecordRef, through voice: VoiceServices) {
        voice.adjust(ref)
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let ref = RecordRef(text: record) {
            Self.run(ref, through: voice)
        }
        return .result()
    }
}

/// `Save as quick-add` on the card of an intake: saves it under the record's name in the one tap, or asks for a name (9.1).
struct SaveRecordAsQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Save as quick-add"
    static let isDiscoverable = false

    @Parameter(title: "Record")
    var record: String
    @Parameter(title: "Name")
    var name: String?

    @Dependency private var voice: VoiceServices

    init() {}

    init(record: RecordRef) {
        self.record = record.text
    }

    static func run(_ ref: RecordRef, name: String?, through voice: VoiceServices) async -> QuickAddSaving {
        await QuickAddSaving.run(from: ref, name: name, through: voice)
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let ref = RecordRef(text: record) else { return .result(dialog: IntentDialog(stringLiteral: QuickAddSaving.nothingSaved)) }
        while true {
            switch await Self.run(ref, name: name, through: voice) {
            case .said(let text): return .result(dialog: IntentDialog(LocalizedStringResource(stringLiteral: text)))
            case .needsName: name = try await $name.requestValue(Ask.dialog("save quick add", "name"))
            }
        }
    }
}
