import Records
import SwiftUI

/// `Delete by Date…`: a from date and a to date no earlier than it, the number of records of every
/// type from the start of the first day to the end of the last, counted again at each change of
/// date, and a delete behind a confirmation naming that number (records 10.4, 10.6, 10.12).
struct DeleteByDatePage: View {
    let model: RecordsModel
    /// Called with the counted scope once the deletion is confirmed.
    let onDelete: (DeletionScope) -> Void
    @State private var from = Date.now
    @State private var to = Date.now
    /// Nil while a count is running.
    @State private var counted: PendingDeletion?
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("From", selection: $from, in: ...Date.now, displayedComponents: .date)
                        .accessibilityIdentifier("DeleteByDateFrom")
                    DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
                        .accessibilityIdentifier("DeleteByDateTo")
                }
                Section {
                    LabeledContent("Records") {
                        if let counted {
                            Text(counted.count, format: .number)
                        } else {
                            ProgressView()
                        }
                    }
                    .accessibilityIdentifier("DeleteByDateCount")
                }
                Section {
                    Button("Delete…", role: .destructive) { confirming = true }
                        .disabled((counted?.count ?? 0) == 0)
                        .accessibilityIdentifier("DeleteByDateDelete")
                        .confirmationDialog(
                            counted.map { EventText.deleteLabel(count: $0.count) } ?? "", isPresented: $confirming,
                            titleVisibility: .hidden, presenting: counted
                        ) { counted in
                            Button(EventText.deleteLabel(count: counted.count), role: .destructive) { onDelete(counted.scope) }
                            Button("Cancel", role: .cancel) {}
                        }
                }
            }
            .navigationTitle("Delete by Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("DeleteByDateClose")
                }
            }
            .onChange(of: from) {
                if to < from { to = from }
            }
            .task(id: [from, to]) {
                // A change of date cancels the count in flight (records design, Deletion).
                counted = nil
                let result = await model.countDays(from: from, through: to)
                if !Task.isCancelled {
                    counted = result
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
