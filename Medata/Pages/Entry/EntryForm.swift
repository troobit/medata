import Dosing
import Records
import SwiftUI
import Tokens

/// What every form of the entry sheet shares: its own rows, the time (records 2.2), and the save
/// control, which stays above the number pad and is disabled until the form can be saved (2.6).
struct EntryForm<Fields: Equatable, Rows: View, Actions: View>: View {
    /// The mode's name; the page carries the identifier `EntryPage.<name>`.
    let name: String
    @Bindable var model: EntryFormModel<Fields>
    let services: EntryServices
    let holdsWork: (Bool) -> Void
    /// Writes a form that saves more than its own record; nil for `model.save`.
    var save: (() async throws -> Void)?
    @ViewBuilder let rows: (Binding<Fields>) -> Rows
    /// Further actions under the save control.
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        List {
            Section { rows($model.fields) }
            Section { EntryTimeRow(time: model.time, pick: model.pick) }
        }
        .accessibilityIdentifier("EntryPage.\(name)")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.s) {
                SaveButton(model.saveLabel) {
                    if let save {
                        try await save()
                        holdsWork(false)
                    } else {
                        await services.finish(try await model.save(), editing: model.editing != nil, holdsWork: holdsWork)
                    }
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
        save: (() async throws -> Void)? = nil, @ViewBuilder rows: @escaping (Binding<Fields>) -> Rows
    ) {
        self.init(name: name, model: model, services: services, holdsWork: holdsWork, save: save, rows: rows) { EmptyView() }
    }
}

extension EntryServices {
    /// After a form's write has returned: the surface holds no work, and a new carbohydrate intake
    /// goes to dosing, which may open the insulin mode (records design, Entry sheet).
    func finish(_ record: Record, editing: Bool, holdsWork: (Bool) -> Void) async {
        holdsWork(false)
        if !editing, case .event(let event) = record, event.type == .intake {
            await afterCarbohydrateSave(event)
        }
    }
}

/// The record's time, which may be earlier than now and never later (2.2).
struct EntryTimeRow: View {
    let time: EntryTime
    let pick: (Date) -> Void

    var body: some View {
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
    @State private var model: EntryFormModel<CarbohydrateAmount>
    @State private var dose: SuggestedDoseModel
    @State private var showsWorking = false

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.configuration = configuration
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: EntryFormModel(configuration: configuration, services: services))
        _dose = State(initialValue: services.suggestedDose(editing: configuration.editing))
    }

    var body: some View {
        EntryForm(name: "carbohydrate", model: model, services: services, holdsWork: holdsWork) { amount in
            CarbohydrateAmountForm(amount: amount, focusedOnAppear: true, suggestedDose: dose.working?.suggested) { showsWorking = true }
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
            await services.finish(record, editing: false, holdsWork: holdsWork)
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
        EntryForm(name: "insulin", model: model.form, services: services, holdsWork: holdsWork, save: model.save) { fields in
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                HStack(spacing: Spacing.m) {
                    // The source line stands for the unit where there is one.
                    NumberField("Units", entry: fields.units, unit: model.sourceLine == nil ? "U" : "", focusedOnAppear: true)
                        .accessibilityIdentifier("EntryField.units")
                    if let shown = model.shown(correction.working) {
                        DosePill(units: shown.suggested, tier: nil) { showsWorking = true }
                    }
                }
                if let sourceLine = model.sourceLine {
                    Text(sourceLine)
                        .font(.metadata.monospacedDigit())
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("EntrySource")
                }
            }
            Picker("Kind", selection: Binding(get: { fields.wrappedValue.kind }, set: model.select)) {
                Text("Bolus").tag(InsulinKind.bolus)
                Text("Basal").tag(InsulinKind.basal)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("EntryInsulinKind")
        }
        .task { await model.fill() }
        .task {
            if model.form.editing == nil { await correction.observe() }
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
        EntryForm(name: "glucose", model: model, services: services, holdsWork: holdsWork) { value in
            NumberField("Glucose", entry: value, unit: "mmol/L", focusedOnAppear: true)
                .accessibilityIdentifier("EntryField.glucose")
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
        EntryForm(name: "activity", model: model, services: services, holdsWork: holdsWork) { fields in
            Picker("Kind", selection: fields.kind) {
                ForEach(ActivityKind.allCases, id: \.self) { kind in
                    Text(EventText.activityKind(kind.rawValue)).tag(kind)
                }
            }
            .accessibilityIdentifier("EntryActivityKind")
            NumberField("Duration", entry: fields.minutes, unit: "min")
                .accessibilityIdentifier("EntryField.minutes")
        }
        .task { await model.openOnLastKind(from: services) }
    }
}
