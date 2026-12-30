import Dosing
import Records
import SwiftUI
import Tokens
import Voice

/// What every form of the entry sheet shares: its own rows, the time (records 2.2), and the save
/// control, which stays above the number pad and is disabled until the form can be saved (2.6).
struct EntryForm<Fields: Equatable, Rows: View, Actions: View>: View {
    /// The mode's name; the page carries the identifier `EntryPage.<name>`.
    let name: String
    let model: EntryFormModel<Fields>
    let services: EntryServices
    let holdsWork: (Bool) -> Void
    /// Writes a form that saves more than its own record; nil for `model.save`.
    var save: (() async throws -> Record)?
    @ViewBuilder let rows: () -> Rows
    /// Further actions under the save control.
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        List {
            Section { rows() }
            Section { EntryTimeRow(time: model.time, unread: model.spoken?.unreadTime, pick: model.pick) }
        }
        .accessibilityIdentifier("EntryPage.\(name)")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.s) {
                SaveButton(model.saveLabel) {
                    let record = if let save { try await save() } else { try await model.save() }
                    await services.finish([record], editing: model.editing != nil, holdsWork: holdsWork)
                }
                .disabled(!model.canSave)
                .accessibilityIdentifier("EntrySave")
                actions()
            }
            .padding(Spacing.m)
        }
        .onChange(of: model.holdsWork, initial: true) { holdsWork(model.holdsWork) }
    }
}

extension EntryForm where Actions == EmptyView {
    init(
        name: String, model: EntryFormModel<Fields>, services: EntryServices, holdsWork: @escaping (Bool) -> Void,
        save: (() async throws -> Record)? = nil, @ViewBuilder rows: @escaping () -> Rows
    ) {
        self.init(name: name, model: model, services: services, holdsWork: holdsWork, save: save, rows: rows) { EmptyView() }
    }
}

extension EntryServices {
    /// After a form's write has returned: the surface holds no work, and a new carbohydrate intake
    /// goes to dosing, which may open the insulin mode (records design, Entry sheet).
    /// Of several records, each is stored by then, so a dose said beside its food counts for it.
    func finish(_ records: [Record], editing: Bool = false, holdsWork: (Bool) -> Void) async {
        holdsWork(false)
        guard !editing else { return }
        for case .event(let event) in records where event.type == .intake {
            await afterCarbohydrateSave(event)
        }
    }
}

/// The record's time, which may be earlier than now and never later (2.2).
struct EntryTimeRow: View {
    let time: EntryTime
    /// The words of a dictated time that could not be taken. They show until the user sets one (voice 6.5).
    var unread: String?
    let pick: (Date) -> Void

    var body: some View {
        if let unread, !time.touched {
            Text("“\(unread)” not understood as a time")
                .foregroundStyle(Color.textSecondary)
                .accessibilityIdentifier("SpokenUnreadTime")
        }
        DatePicker("Time", selection: Binding(get: { time.picked }, set: { pick($0) }), in: ...Date.now)
            .datePickerStyle(.compact)
            .accessibilityIdentifier("EntryTime")
    }
}

// MARK: - The four forms

struct CarbohydrateEntryForm: View {
    private let configuration: EntryConfiguration
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    /// Takes what the user chooses of a dictated food, and gives the food with its new figures.
    private let choose: (VoiceResolver.Choice) async -> SpokenEntryModel.Item?
    @State private var model: EntryFormModel<CarbohydrateAmount>
    @State private var dose: SuggestedDoseModel
    @State private var showsWorking = false

    init(
        configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void,
        choose: @escaping (VoiceResolver.Choice) async -> SpokenEntryModel.Item? = { _ in nil }
    ) {
        self.choose = choose
        self.configuration = configuration
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: EntryFormModel(configuration: configuration, services: services))
        _dose = State(initialValue: services.suggestedDose(editing: configuration.editing))
    }

    var body: some View {
        EntryForm(name: "carbohydrate", model: model, services: services, holdsWork: holdsWork) {
            CarbohydrateRows(model: model, focusedOnAppear: true, suggestedDose: dose.working?.suggested, showWorking: { showsWorking = true }, choose: take)
        } actions: {
            if configuration.showsPresetAction {
                PresetAction(model: model, services: services, holdsWork: holdsWork)
            }
        }
        .onChange(of: model.subject, initial: true) { dose.subject = model.subject }
        .task { await dose.observe() }
        .pageSheet(DoseWorkingPage.sheetName, isPresented: $showsWorking) {
            if let working = dose.working {
                DoseWorkingPage(working: working)
            }
        }
    }

    /// The form and its suggested dose take the new figures here and not from an `onChange`, which
    /// SwiftUI can drop while the amount is turning.
    private func take(_ choice: VoiceResolver.Choice) {
        Task {
            guard let item = await choose(choice) else { return }
            model.take(item)
            dose.subject = model.subject
        }
    }
}

/// `Save 62 g and add preset` (3.4): asks for the preset's name, then saves the entry and the
/// preset, and closes the sheet as the save control does.
private struct PresetAction: View {
    let model: EntryFormModel<CarbohydrateAmount>
    let services: EntryServices
    let holdsWork: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var action = SaveAction()
    @State private var asksName = false
    @State private var name = ""

    var body: some View {
        Button(model.presetActionLabel) { asksName = true }
            .buttonStyle(.wide)
            .disabled(!model.canSave || action.isSaving)
            .accessibilityIdentifier("EntrySaveAndAddPreset")
            .alert("Preset name", isPresented: $asksName) {
                TextField("Name", text: $name)
                    .accessibilityIdentifier("EntryPresetName")
                Button("Save") { Task { await save() } }
                    .disabled((try? model.preset(named: name)) == nil)
                Button("Cancel", role: .cancel) {}
            }
        if action.failed {
            Text(SaveButton.failureLine)
        }
    }

    private func save() async {
        await action.run {
            let record = try await model.saveAndAddPreset(named: name, to: services.presets)
            await services.finish([record], holdsWork: holdsWork)
        } feedback: {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } dismiss: {
            dismiss()
        }
    }
}

/// A new dose opens on the value dosing gives it, named by the line beneath it, with the correction's
/// suggested dose beside it where that shows (dosing 6.1, section 8).
struct InsulinEntryForm: View {
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    @State private var model: InsulinFormModel
    @State private var correction: SuggestedDoseModel
    @State private var showsWorking = false

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: InsulinFormModel(configuration: configuration, services: services))
        _correction = State(initialValue: services.correction())
    }

    var body: some View {
        EntryForm(name: "insulin", model: model.form, services: services, holdsWork: holdsWork, save: model.save) {
            InsulinRows(model: model, focusedOnAppear: true, correction: model.shown(correction.working)?.suggested) { showsWorking = true }
        }
        .task { await model.fill() }
        .task {
            if model.form.editing == nil, model.form.spoken == nil { await correction.observe() }
        }
        .pageSheet(DoseWorkingPage.sheetName, isPresented: $showsWorking) {
            if let working = correction.working {
                DoseWorkingPage(working: working)
            }
        }
    }
}

struct GlucoseEntryForm: View {
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    @State private var model: EntryFormModel<NumberEntry>

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: EntryFormModel(configuration: configuration, services: services))
    }

    var body: some View {
        EntryForm(name: "glucose", model: model, services: services, holdsWork: holdsWork) {
            GlucoseRow(model: model, focusedOnAppear: true)
        }
    }
}

struct ActivityEntryForm: View {
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    @State private var model: EntryFormModel<ActivityFields>

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: EntryFormModel(configuration: configuration, services: services))
    }

    var body: some View {
        EntryForm(name: "activity", model: model, services: services, holdsWork: holdsWork) {
            ActivityRows(model: model)
        }
        .task { await model.openOnLastKind(from: services) }
    }
}

// MARK: - Their rows

// Each form's own rows, apart from the time and the save control: the list of several dictated
// records shows them too. A dictated value needs no number pad, so only an empty field brings it up.

struct CarbohydrateRows: View {
    @Bindable var model: EntryFormModel<CarbohydrateAmount>
    var focusedOnAppear = false
    var suggestedDose: Int?
    var showWorking: () -> Void = {}
    let choose: (VoiceResolver.Choice) -> Void

    var body: some View {
        if let item = model.spoken {
            FoodRows(item: item, choose: choose)
        }
        CarbohydrateAmountForm(
            amount: $model.fields, focusedOnAppear: focusedOnAppear && (model.spoken?.lacksFigure ?? true),
            suggestedDose: suggestedDose, showWorking: showWorking
        )
    }
}

struct InsulinRows: View {
    @Bindable var model: InsulinFormModel
    var focusedOnAppear = false
    /// The correction's suggested dose, where it shows.
    var correction: Int?
    var showWorking: () -> Void = {}

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.xs) {
            HStack(spacing: Spacing.m) {
                // The source line stands for the unit where there is one.
                NumberField(
                    "Units", entry: Bindable(model.form).fields.units, unit: model.sourceLine == nil ? "U" : "",
                    focusedOnAppear: focusedOnAppear && (model.form.spoken == nil || model.form.fields.units.scaled == nil)
                )
                .accessibilityIdentifier("EntryField.units")
                if let correction {
                    DosePill(units: correction, tier: nil, onTap: showWorking)
                }
            }
            if let sourceLine = model.sourceLine {
                Text(sourceLine)
                    .font(.metadata.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("EntrySource")
            }
        }
        Picker("Kind", selection: Binding(get: { model.form.fields.kind }, set: { $0.map(model.select) })) {
            Text("Bolus").tag(InsulinKind?.some(.bolus))
            Text("Basal").tag(InsulinKind?.some(.basal))
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("EntryInsulinKind")
    }
}

struct GlucoseRow: View {
    @Bindable var model: EntryFormModel<NumberEntry>
    var focusedOnAppear = false

    var body: some View {
        NumberField(
            "Glucose", entry: $model.fields, unit: "mmol/L",
            focusedOnAppear: focusedOnAppear && (model.spoken == nil || model.fields.scaled == nil)
        )
        .accessibilityIdentifier("EntryField.glucose")
    }
}

struct ActivityRows: View {
    @Bindable var model: EntryFormModel<ActivityFields>

    var body: some View {
        Picker("Kind", selection: $model.fields.kind) {
            if model.fields.kind == nil {
                Text("–").tag(ActivityKind?.none)
            }
            ForEach(ActivityKind.allCases, id: \.self) { kind in
                Text(EventText.activityKind(kind.rawValue)).tag(ActivityKind?.some(kind))
            }
        }
        .accessibilityIdentifier("EntryActivityKind")
        NumberField("Duration", entry: $model.fields.minutes, unit: "min")
            .accessibilityIdentifier("EntryField.minutes")
    }
}
