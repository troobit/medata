import AppIntents
import Records
import SwiftUI
import Tokens

/// What Siri shows of a record made by voice (voice 1.3, 5.1, 9.1): the record as it is stored now, with
/// the buttons that put it right. Its buttons run intents, as the app may not be running.
struct RecordCard: View {
    struct Content: Equatable {
        let record: RecordRef
        let symbol: RecordSymbol
        /// The food, where the line does not name it.
        let name: String?
        let line: String
        /// Whether the record can become a quick add: a meal or an intake that is not one already.
        let offersQuickAdd: Bool
    }

    /// Nil once the record is removed.
    let content: Content?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let content {
                HStack(spacing: Spacing.m) {
                    Image(systemName: content.symbol.name)
                        .foregroundStyle(content.symbol.tint)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let name = content.name { Text(name) }
                        Text(content.line)
                            .font(.row)
                    }
                    .foregroundStyle(Color.textPrimary)
                }
                HStack(spacing: Spacing.s) {
                    Button(intent: UndoRecordIntent(record: content.record.text)) { label("Undo") }
                    Button(intent: AdjustRecordIntent(record: content.record.text)) { label("Adjust") }
                }
                if content.offersQuickAdd {
                    Button(intent: SaveRecordAsQuickAddIntent(record: content.record.text)) { label("Save as quick-add") }
                }
            } else {
                Text("Removed")
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .buttonStyle(.bordered)
        .tint(Color.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.m)
    }

    private func label(_ title: String) -> some View {
        Text(title).frame(maxWidth: .infinity)
    }
}
