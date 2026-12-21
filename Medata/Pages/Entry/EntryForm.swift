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
    /// A write of the form's own in place of the entry sheet's; the insulin form saves a new dose
    /// through dosing.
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
                        services.finish(try await model.save(), editing: model.editing != nil, holdsWork: holdsWork)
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
    func finish(_ record: Record, editing: Bool, holdsWork: (Bool) -> Void) {
        holdsWork(false)
        if !editing, case .event(let event) = record, event.type == .intake {
            afterCarbohydrateSave(event)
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
    /// The suggested dose for the amount (dosing 6.1). Made as the form appears, since it reads the database.
    @State private var dose: SuggestedDoseModel?
    /// The working the pill was showing when it was tapped.
    @State private var shownWorking: DoseWorking?
    @State private var showsWorking = false

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.configuration = configuration
        self.services = services
        self.holdsWork = holdsWork
        _model = State(initialValue: EntryFormModel(configuration: configuration, services: services))
    }

    var body: some View {
        EntryForm(name: "carbohydrate", model: model, services: services, holdsWork: holdsWork) { amount in
            CarbohydrateAmountForm(amount: amount, focusedOnAppear: true, dose: dose?.working) { working in
                shownWorking = working
                showsWorking = true
            }
        } actions: {
            if configuration.showsPresetAction {
                PresetAction(model: model, services: services, holdsWork: holdsWork)
            }
        }
        .doseWorkingSheet(isPresented: $showsWorking, working: shownWorking)
        .task {
            guard dose == nil else { return }
            dose = services.suggestedDose?(model.doseReference)
            dose?.subject = model.doseSubject()
        }
        .onChange(of: model.doseSubject()) { _, subject in dose?.subject = subject }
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
            services.finish(record, editing: false, holdsWork: holdsWork)
        } feedback: {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } dismiss: {
            dismiss()
        }
    }
}

/// The insulin form (records 5.1). A new dose opens on the value dosing chooses, names its source
/// beneath it and is saved through dosing (dosing section 8, 9.1); a stored dose is Records' own
/// edit and names no source (8.5).
struct InsulinEntryForm: View {
    private let services: EntryServices
    private let holdsWork: (Bool) -> Void
    @State private var sheet: InsulinSheetModel
    /// The correction at the present moment, for the pill (dosing 6.1). Made as the form appears.
    @State private var dose: SuggestedDoseModel?
    /// The working the pill was showing when it was tapped.
    @State private var shownWorking: DoseWorking?
    @State private var showsWorking = false

    init(configuration: EntryConfiguration, services: EntryServices, holdsWork: @escaping (Bool) -> Void) {
        self.services = services
        self.holdsWork = holdsWork
        _sheet = State(initialValue: InsulinSheetModel(configuration: configuration, services: services))
    }

    var body: some View {
        EntryForm(name: "insulin", model: sheet.form, services: services, holdsWork: holdsWork, save: save) { fields in
            NumberField("Units", entry: fields.units, unit: "U", focusedOnAppear: true)
                .accessibilityIdentifier("EntryField.units")
            if let line = sheet.sourceLine {
                Text(line)
                    .font(.secondaryValue)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityIdentifier("EntrySource")
            }
            if sheet.offersCorrection, let working = dose?.working, working.correction.absent.isEmpty {
                DosePill(units: working.suggested) {
                    shownWorking = working
                    showsWorking = true
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Picker("Kind", selection: fields.kind) {
                Text("Bolus").tag(InsulinKind.bolus)
                Text("Basal").tag(InsulinKind.basal)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("EntryInsulinKind")
        }
        .doseWorkingSheet(isPresented: $showsWorking, working: shownWorking)
        .task {
            await sheet.load()
            if sheet.isNew, dose == nil {
                dose = services.suggestedDose?(.present)
            }
        }
        .onChange(of: sheet.form.fields) { sheet.fieldsChanged() }
    }

    /// A new dose goes through dosing where the app has it; an edit is the entry sheet's own write.
    private var save: (() async throws -> Void)? {
        guard sheet.savesThroughDosing else { return nil }
        return { try await sheet.save() }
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
