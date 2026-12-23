import Records
import SwiftUI
import Tokens

/// Delete by date (records 10.4): a from date and a to date, and the number of records of every
/// type between them, which follows the dates. The deletion itself is the Records page's.
struct DeleteByDatePage: View {
    static let sheetName = "DeleteByDate"

    /// Given the scope the confirmation named, once it is confirmed.
    let delete: (DeletionScope) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var model: DeleteByDateModel
    @State private var confirms = false

    init(services: EntryServices, delete: @escaping (DeletionScope) -> Void) {
        self.delete = delete
        _model = State(initialValue: DeleteByDateModel(database: services.database, log: services.log))
    }

    var body: some View {
        List {
            Section {
                DatePicker("From", selection: $model.from, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .accessibilityIdentifier("DeleteFrom")
                DatePicker("To", selection: $model.to, in: model.from..., displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .accessibilityIdentifier("DeleteTo")
            }
            Section {
                Button(EventText.deleteLabel(count: model.counted?.count ?? 0), role: .destructive) { confirms = true }
                    .disabled((model.counted?.count ?? 0) == 0)
                    .accessibilityIdentifier("DeleteByDateCount")
                    .confirmationDialog("", isPresented: $confirms) {
                        if let counted = model.counted {
                            Button(EventText.deleteLabel(count: counted.count), role: .destructive) {
                                delete(counted.scope)
                                dismiss()
                            }
                            .accessibilityIdentifier("ConfirmDelete")
                        }
                        Button("Cancel", role: .cancel) {}
                    }
            }
        }
        .accessibilityIdentifier("DeleteByDatePage")
        .noteScreen("Records/DeleteByDate")
        .onAppear { model.recount() }
        .navigationTitle("Delete by Date")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("DeleteByDateClose")
            }
        }
    }
}
