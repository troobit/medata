import AppIntents
import Foundation
import Navigation
import Records

// The card Siri shows of a record, and what its buttons run (voice 5.1, 9.1). None is a tool, and none
// is offered anywhere but on the card. Each names its record by `RecordRef.text`, as an intent keeps
// its values as the system stores them.

extension RecordRef {
    /// An event's identity, or a reading's number: neither can be taken for the other.
    nonisolated var text: String {
        switch self {
        case .event(let id): id.uuidString
        case .reading(let seq): String(seq)
        }
    }

    nonisolated init?(text: String) {
        if let seq = Int64(text) {
            self = .reading(seq)
        } else if let id = UUID(uuidString: text) {
            self = .event(id)
        } else {
            return nil
        }
    }
}

/// Gives the system the card, and again after each use of one of its buttons.
struct RecordCardIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Record card"
    static let isDiscoverable = false

    @Parameter(title: "Record") var record: String

    @Dependency private var voice: VoiceServices

    init() {}
    init(record: String) { self.record = record }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: RecordCard(content: try await voice.card(RecordRef(text: record))))
    }
}

struct UndoRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Record") var record: String

    @Dependency private var voice: VoiceServices

    init() {}
    init(record: String) { self.record = record }

    static func run(_ record: String, through voice: VoiceServices) async throws {
        guard let ref = RecordRef(text: record) else { return }
        _ = try await voice.undo(ref)
    }

    func perform() async throws -> some IntentResult {
        try await Self.run(record, through: voice)
        return .result()
    }
}

/// Opens the record's editor in Records.
struct AdjustRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Adjust"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Record") var record: String

    @Dependency private var prefill: EntryPrefill
    @Dependency private var router: AppRouter

    init() {}
    init(record: String) { self.record = record }

    @MainActor
    static func run(_ record: String, prefill: EntryPrefill, router: AppRouter) {
        guard let ref = RecordRef(text: record) else { return }
        prefill.openEditor(of: ref, through: router)
    }

    func perform() async throws -> some IntentResult {
        await Self.run(record, prefill: prefill, router: router)
        return .result()
    }
}

struct SaveRecordAsQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Save as quick-add"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Record") var record: String
    @Parameter(title: "Name", requestValueDialog: .asking("name", of: "save quick add")) var name: String?

    @Dependency private var voice: VoiceServices

    init() {}
    init(record: String) { self.record = record }

    static func run(_ record: String, name: String?, through voice: VoiceServices) async -> QuickAddOutcome {
        // Never nil here, which would save the last meal and not this record.
        guard let ref = RecordRef(text: record) else { return .said("Nothing was saved.") }
        return await .save(from: ref, name: name, through: voice)
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        while true {
            switch await Self.run(record, name: name, through: voice) {
            case .said(let words): return .result(dialog: "\(words)")
            case .needsName: name = try await $name.requestValue(.asking("name", of: "save quick add"))
            }
        }
    }
}
