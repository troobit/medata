import Records
import SwiftUI
import Tokens
import Voice

/// The several records of one dictated sentence (voice 6.4): the form of each, saved in the order said.
@Observable final class SpokenListModel {
    /// The form of one record, as the sheet shows it alone in that record's mode.
    enum Form {
        case carbohydrate(EntryFormModel<CarbohydrateAmount>)
        case insulin(InsulinFormModel)
        case glucose(EntryFormModel<NumberEntry>)
        case activity(EntryFormModel<ActivityFields>)

        var canSave: Bool {
            switch self {
            case .carbohydrate(let model): model.canSave
            case .insulin(let model): model.form.canSave
            case .glucose(let model): model.canSave
            case .activity(let model): model.canSave
            }
        }
    }

    struct Entry: Identifiable {
        let id: UUID
        /// The part of the sentence it came from.
        let words: String
        /// Nil for words that are no request, which the save leaves out (6.5).
        let form: Form?
    }

    /// What is still to be saved, and the words that were not understood.
    private(set) var entries: [Entry]
    /// The intakes written, which go to dosing once every record is (dosing 8.6).
    @ObservationIgnored private var intakes: [Event] = []
    /// What each item's form was last given.
    @ObservationIgnored private var given: [UUID: Resolution]
    @ObservationIgnored private let services: EntryServices

    init(items: [SpokenEntryModel.Item], heard: String, services: EntryServices) {
        self.services = services
        given = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.resolution.map { (item.id, $0) } })
        entries = items.map { item in
            guard let configuration = EntryConfiguration(spoken: item, heard: heard) else { return Entry(id: item.id, words: item.words, form: nil) }
            let form: Form =
                switch configuration.mode {
                case .intake, .carbohydrate: .carbohydrate(EntryFormModel(configuration: configuration, services: services))
                case .insulin: .insulin(InsulinFormModel(configuration: configuration, services: services))
                case .glucose: .glucose(EntryFormModel(configuration: configuration, services: services))
                case .activity: .activity(EntryFormModel(configuration: configuration, services: services))
                }
            return Entry(id: item.id, words: item.words, form: form)
        }
    }

    private var forms: [Form] { entries.compactMap(\.form) }

    /// Disabled while any record has an empty field, as each form's own save is (6.5).
    var canSave: Bool { !forms.isEmpty && forms.allSatisfy(\.canSave) }

    /// `Save 2 records`.
    var saveLabel: String { forms.count == 1 ? "Save 1 record" : "Save \(forms.count) records" }

    /// Gives each amount form what its intake has become, after a choice of food or quick add. A form whose item
    /// is as it was keeps what it holds, a weight changed on its wheel included.
    func take(_ items: [SpokenEntryModel.Item]) {
        for item in items where given[item.id] != item.resolution {
            given[item.id] = item.resolution
            if case .carbohydrate(let model) = entries.first(where: { $0.id == item.id })?.form {
                model.fields.take(item.resolution)
            }
        }
    }

    /// Runs each form's own save in the order said. A record written leaves the list, so where a write throws
    /// the rest stay and the next save writes only those.
    func save() async throws {
        for entry in entries {
            switch entry.form {
            case .carbohydrate(let model): note(try await model.save())
            case .insulin(let model): try await model.save()
            case .glucose(let model): try await model.save()
            case .activity(let model): try await model.save()
            case nil: continue
            }
            entries.removeAll { $0.id == entry.id }
        }
        // After the last write, so a dose said in the same sentence is stored before dosing asks whether to offer one.
        for intake in intakes {
            await services.afterCarbohydrateSave(intake)
        }
    }

    private func note(_ record: Record) {
        if case .event(let event) = record { intakes.append(event) }
    }
}

/// One section for each record of the sentence, holding the rows of that record's form, and one save for them all.
struct SpokenList: View {
    static let notUnderstood = "Not understood"

    let items: [SpokenEntryModel.Item]
    let holdsWork: (Bool) -> Void
    let choose: (VoiceResolver.Choice, UUID) -> Void
    @State private var model: SpokenListModel

    init(
        items: [SpokenEntryModel.Item], heard: String, services: EntryServices, holdsWork: @escaping (Bool) -> Void,
        choose: @escaping (VoiceResolver.Choice, UUID) -> Void
    ) {
        self.items = items
        self.holdsWork = holdsWork
        self.choose = choose
        _model = State(initialValue: SpokenListModel(items: items, heard: heard, services: services))
    }

    var body: some View {
        List(model.entries) { entry in
            Section(entry.words) {
                switch entry.form {
                case .carbohydrate(let form):
                    AmountRows(model: form) { choose($0, entry.id) }
                case .insulin(let form):
                    InsulinRows(model: form, units: Bindable(form.form).fields.units)
                    EntryTimeRows(model: form.form)
                case .glucose(let form):
                    NumberField("Glucose", entry: Bindable(form).fields, unit: "mmol/L")
                        .accessibilityIdentifier("EntryField.glucose")
                    EntryTimeRows(model: form)
                case .activity(let form):
                    ActivityRows(fields: Bindable(form).fields)
                    EntryTimeRows(model: form)
                case nil:
                    Text(Self.notUnderstood)
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("SpokenNotUnderstood")
                }
            }
        }
        .accessibilityIdentifier("EntryPage.spoken")
        .safeAreaInset(edge: .bottom) {
            SaveButton(model.saveLabel) {
                try await model.save()
                holdsWork(false)
            }
            .disabled(!model.canSave)
            .accessibilityIdentifier("EntrySave")
            .padding(Spacing.m)
        }
        .onChange(of: items) { model.take(items) }
    }
}

/// The amount form's rows, with those of the food dictated.
private struct AmountRows: View {
    @Bindable var model: EntryFormModel<CarbohydrateAmount>
    let choose: (VoiceResolver.Choice) -> Void

    var body: some View {
        FoodRows(amount: $model.fields, choose: choose)
        CarbohydrateAmountForm(amount: $model.fields)
        EntryTimeRows(model: model)
    }
}
