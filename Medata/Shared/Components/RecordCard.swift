import AppIntents
import Records
import SwiftUI
import Tokens

/// The card Siri shows of a record voice wrote (voice 5.1, 9.1): its line, and a button for each thing that can be
/// done to it. Once the record is gone it says so and offers nothing. It is shown outside the app, so it reads no
/// environment.
struct RecordCard: View {
    /// What the card shows of one record.
    nonisolated struct Content: Equatable, Sendable {
        enum Action: Equatable, Sendable { case undo, adjust, saveQuickAdd }

        var ref: RecordRef?
        /// Nil where the record is no longer stored.
        var line: String?
        var actions: [Action]

        static let removed = Content(ref: nil, line: nil, actions: [])
    }

    static let removed = "Removed"

    let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(content.line ?? Self.removed)
                .font(.row)
                .foregroundStyle(content.line == nil ? Color.textSecondary : Color.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("RecordCardLine")
            if let ref = content.ref, !content.actions.isEmpty {
                HStack(spacing: Spacing.s) {
                    ForEach(content.actions, id: \.self) { button($0, for: ref) }
                }
                .buttonStyle(.bordered)
                .font(.secondaryValue)
            }
        }
        .padding(Spacing.l)
    }

    @ViewBuilder
    private func button(_ action: Content.Action, for ref: RecordRef) -> some View {
        switch action {
        case .undo: Button(Self.title(.undo), role: .destructive, intent: UndoRecordIntent(record: ref))
        case .adjust: Button(Self.title(.adjust), intent: AdjustRecordIntent(record: ref))
        case .saveQuickAdd: Button(Self.title(.saveQuickAdd), intent: SaveRecordAsQuickAddIntent(record: ref))
        }
    }

    nonisolated static func title(_ action: Content.Action) -> String {
        switch action {
        case .undo: "Undo"
        case .adjust: "Adjust"
        case .saveQuickAdd: "Save as quick-add"
        }
    }
}

extension RecordCard.Content.Action: Hashable {}

extension RecordCard.Content {
    /// The card of a stored record: the line said of it as it was written, or else its line as stored. An intake
    /// whose figures a quick add may have can be saved as one. A record that is not stored is `removed`.
    @MainActor
    init(of ref: RecordRef?, said line: String?, through voice: VoiceServices) async {
        guard let ref, let stored = try? await voice.stored(ref) else {
            self = .removed
            return
        }
        var actions: [Action] = [.undo, .adjust]
        if case .event(let event) = stored, event.type == .intake, QuickAddName.allows(event) {
            actions.append(.saveQuickAdd)
        }
        self.init(ref: ref, line: line ?? VoiceServices.line(of: stored), actions: actions)
    }
}
