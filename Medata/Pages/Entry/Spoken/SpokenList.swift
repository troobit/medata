import Records
import SwiftUI
import Tokens
import Voice

/// The records of one sentence, a section each with the rows of its own form, and one control that saves
/// them all (voice 6.4). Words that are no request are a row of their own and are saved as nothing (6.5).
struct SpokenList: View {
    private let items: [SpokenEntryModel.Item]
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    private let choose: (VoiceResolver.Choice, SpokenEntryModel.Item.ID) -> Void
    @State private var model: SpokenListModel

    init(
        items: [SpokenEntryModel.Item], configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void,
        choose: @escaping (VoiceResolver.Choice, SpokenEntryModel.Item.ID) -> Void
    ) {
        self.items = items
        self.services = services
        self.holdsWork = holdsWork
        self.choose = choose
        _model = State(initialValue: SpokenListModel(items: items, configuration: configuration, services: services))
    }

    var body: some View {
        List {
            ForEach(model.rows) { row in
                Section { rows(row) }
            }
        }
        .accessibilityIdentifier("EntryPage.spoken")
        .safeAreaInset(edge: .bottom) {
            SaveButton(model.saveLabel) {
                try await model.save()
                await services.finish(model.written, holdsWork: holdsWork)
            }
            .disabled(!model.canSave)
            .accessibilityIdentifier("EntrySave")
            .padding(Spacing.m)
        }
        .onAppear { holdsWork(true) }
        .onChange(of: items) { items.forEach(model.take) }
    }

    @ViewBuilder
    private func rows(_ row: SpokenListModel.Row) -> some View {
        switch row.form {
        case .carbohydrate(let form):
            CarbohydrateRows(model: form) { choose($0, row.id) }
            time(form)
        case .insulin(let model):
            InsulinRows(model: model)
            time(model.form)
        case .glucose(let form):
            GlucoseRow(model: form)
            time(form)
        case .activity(let form):
            ActivityRows(model: form)
            time(form)
        case .words(let words):
            Text(words)
                .foregroundStyle(Color.textSecondary)
                .accessibilityIdentifier("SpokenWords")
        }
    }

    private func time<Fields>(_ form: EntryFormModel<Fields>) -> some View {
        EntryTimeRow(time: form.time, unread: form.spoken?.unreadTime, pick: form.pick)
    }
}

/// The list apart from its view: the forms' own models, saved in the order said.
@Observable
final class SpokenListModel {
    enum Form {
        case carbohydrate(EntryFormModel<CarbohydrateAmount>)
        case insulin(InsulinFormModel)
        case glucose(EntryFormModel<NumberEntry>)
        case activity(EntryFormModel<ActivityFields>)
        /// Words that are no request.
        case words(String)
    }

    struct Row: Identifiable {
        let id: SpokenEntryModel.Item.ID
        let form: Form
    }

    private(set) var rows: [Row]
    /// The records stored so far, over every press.
    @ObservationIgnored private(set) var written: [Record] = []

    init(items: [SpokenEntryModel.Item], configuration: EntryConfiguration, services: EntryServices) {
        rows = items.map { item in
            guard let mode = item.mode else { return Row(id: item.id, form: .words(item.words)) }
            var opened = configuration.opened(on: item, mode)
            // The sheet was opened for one dose, and here may be two.
            opened.insulin = nil
            let form: Form = switch mode {
            case .intake, .carbohydrate: .carbohydrate(EntryFormModel(configuration: opened, services: services))
            case .insulin: .insulin(InsulinFormModel(configuration: opened, services: services))
            case .glucose: .glucose(EntryFormModel(configuration: opened, services: services))
            case .activity: .activity(EntryFormModel(configuration: opened, services: services))
            }
            return Row(id: item.id, form: form)
        }
    }

    private var records: [Row] {
        rows.filter { if case .words = $0.form { false } else { true } }
    }

    var saveLabel: String { "Save \(records.count) \(records.count == 1 ? "record" : "records")" }

    /// One tap saves every record, so each has to be complete.
    var canSave: Bool {
        records.allSatisfy {
            switch $0.form {
            case .carbohydrate(let form): form.canSave
            case .insulin(let model): model.form.canSave
            case .glucose(let form): form.canSave
            case .activity(let form): form.canSave
            case .words: true
            }
        }
    }

    /// Takes the figures of a food whose choice or amount changed.
    func take(_ item: SpokenEntryModel.Item) {
        if case .carbohydrate(let form) = rows.first(where: { $0.id == item.id })?.form { form.take(item) }
    }

    /// Where a write throws, what is stored leaves the list, so the next press writes only the rest.
    func save() async throws {
        var stored: Set<Row.ID> = []
        do {
            for row in records {
                written.append(try await save(row.form))
                stored.insert(row.id)
            }
        } catch {
            rows.removeAll { stored.contains($0.id) }
            throw error
        }
    }

    private func save(_ form: Form) async throws -> Record {
        switch form {
        case .carbohydrate(let form): try await form.save()
        case .insulin(let model): try await model.save()
        case .glucose(let form): try await form.save()
        case .activity(let form): try await form.save()
        case .words: throw EntryError.outOfRange
        }
    }
}
