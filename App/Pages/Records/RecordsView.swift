import GlucoseWidgetShared
import Persistence
import PortableContracts
import SwiftUI

// The unified Records surface (home-router design: Records replaces Data,
// Req 3). Supersedes the meal-only DataView (Decision 6): one chronological
// timeline of meals, insulin doses, and glucose readings, most-recent-first,
// with no filtering or windowing (Decision 8). Owns its own NavigationStack
// per the one-stack-per-sheet rule, same as DataView did.
struct RecordsView: View {
    let store: any PersistenceStore

    @Environment(\.dismiss) private var dismiss
    @State private var model: RecordsModel
    @State private var path: [MealRoute] = []

    // Deletion surfaces (specs/ui/records-deletion): edit-mode multi-select
    // with Select All + confirmed bulk delete, and a date-range purge sheet.
    // Selection keys are RecordRow.id (String).
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<String> = []
    @State private var showBulkDeleteConfirm = false
    @State private var showDateRangeSheet = false
    @State private var showDeleteAllConfirm = false
    @State private var editingIntake: IntakeRecord?

    // `glucoseWidget` is the deletion route to the published snapshot
    // (fingerprick-glucose Req 6.2) and nothing else — this surface never
    // reads it. nil under the UI-test harness, which builds no publisher.
    init(store: any PersistenceStore, glucoseWidget: GlucoseWidgetPublisher? = nil) {
        self.store = store
        _model = State(initialValue: RecordsModel(store: store, glucoseWidget: glucoseWidget))
    }

    var body: some View {
        NavigationStack(path: $path) {
            List(selection: $selection) {
                ForEach(model.rows) { row in
                    rowView(row)
                        .tag(row.id)
                }
                .onDelete { offsets in
                    let toDelete = offsets.map { model.rows[$0] }
                    Task {
                        for row in toDelete { await model.delete(row) }
                    }
                }
            }
            // Deliberately untitled (snaqui Req 4); inline mode so no
            // large-title band is reserved.
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.editMode, $editMode)
            .toolbar { toolbarContent }
            .confirmationDialog(
                "Delete \(recordCountLabel(selection.count))?",
                isPresented: $showBulkDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) { deleteSelected() }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Delete all \(recordCountLabel(model.rows.count))?",
                isPresented: $showDeleteAllConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) {
                    let rows = model.rows
                    Task { await model.deleteBulk(rows) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showDateRangeSheet) {
                DateRangePurgeSheet(model: model)
            }
            .sheet(item: $editingIntake) { record in
                CarbEntrySheet(store: store, editing: record.entry)
            }
            .navigationDestination(for: MealRoute.self) { route in
                mealRouteDestination(route, store: store, path: $path)
            }
        }
        .task { await model.start() }
    }

    private var isEditing: Bool { editMode == .active }

    private var allSelected: Bool {
        !model.rows.isEmpty && selection.count == model.rows.count
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            CloseCoverButton { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(isEditing ? "Done" : "Select") {
                let exiting = isEditing
                withAnimation {
                    editMode = exiting ? .inactive : .active
                    if exiting { selection.removeAll() }
                }
            }
            .accessibilityIdentifier("records.selectToggle")
        }
        if !isEditing {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Delete by Date…", role: .destructive) {
                        showDateRangeSheet = true
                    }
                    // One-tap full-history purge: clearing debug-era records
                    // must not require picker work — stale records would
                    // otherwise feed the meal-glucose regression suggestions
                    // (records-deletion smolspec).
                    Button("Delete All Records…", role: .destructive) {
                        showDeleteAllConfirm = true
                    }
                    .disabled(model.rows.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("records.menu")
            }
        }
        if isEditing {
            ToolbarItemGroup(placement: .bottomBar) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    selection = allSelected ? [] : Set(model.rows.map(\.id))
                }
                .accessibilityIdentifier("records.selectAll")
                Spacer()
                Button(role: .destructive) {
                    showBulkDeleteConfirm = true
                } label: {
                    Text("Delete (\(selection.count))")
                }
                .disabled(selection.isEmpty)
                .accessibilityIdentifier("records.deleteSelected")
            }
        }
    }

    private func deleteSelected() {
        let rows = model.rows.filter { selection.contains($0.id) }
        Task {
            await model.deleteBulk(rows)
            withAnimation {
                selection.removeAll()
                editMode = .inactive
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: RecordRow) -> some View {
        switch row {
        case .meal(let meal):
            NavigationLink(value: MealRoute.result(meal.record)) {
                MealRecordRow(meal: meal)
            }
            #if FIELD_LOOP
            // Annotate a past capture without opening it (ml-feedback-loop
            // Req 2.1). The note links to THIS row's meal rather than to the
            // list the screenshot will show, which is why it overrides the
            // mounted context instead of relying on it.
            .contextMenu {
                Button("Field note") {
                    FieldNoteController.shared.invoke(
                        meal: FieldNoteMealLink(mealID: meal.record.id),
                        screenID: "records.meal"
                    )
                }
            }
            #endif
        case .insulin(let entry):
            InsulinRecordRow(entry: entry)
        case .glucose(let reading):
            // Deletable since records-deletion Decision 3 (supersedes
            // home-router Req 3.5 read-only).
            GlucoseRecordRow(reading: reading)
        case .intake(let record):
            if isEditing {
                IntakeRecordRow(record: record)
            } else {
                Button {
                    editingIntake = record
                } label: {
                    IntakeRecordRow(record: record)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens carbohydrate details")
            }
        case .activity(let entry):
            ActivityRecordRow(entry: entry)
        }
    }
}

// Date-range purge sheet (records-deletion): From/To pickers defaulting to
// the earliest record → now, a live count of records in range, and a
// confirmed destructive delete through the same batched path as bulk
// selection. Colocated to avoid a project.pbxproj entry for a new file.
private struct DateRangePurgeSheet: View {
    let model: RecordsModel

    @Environment(\.dismiss) private var dismiss
    @State private var fromDate: Date = .now
    @State private var toDate: Date = .now
    @State private var showConfirm = false

    private var range: ClosedRange<Date> {
        let start = Calendar.current.startOfDay(for: fromDate)
        let end = Calendar.current.date(
            byAdding: DateComponents(day: 1, second: -1),
            to: Calendar.current.startOfDay(for: toDate)
        ) ?? toDate
        return start...max(start, end)
    }

    private var inRangeCount: Int { model.rows(in: range).count }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("From", selection: $fromDate, displayedComponents: .date)
                DatePicker("To", selection: $toDate, displayedComponents: .date)
                LabeledContent("Records in range", value: "\(inRangeCount)")
                Button(role: .destructive) {
                    showConfirm = true
                } label: {
                    Text("Delete \(recordCountLabel(inRangeCount))")
                        .frame(maxWidth: .infinity)
                }
                .disabled(inRangeCount == 0)
                .accessibilityIdentifier("records.rangeDelete")
            }
            .navigationTitle("Delete by Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete \(recordCountLabel(inRangeCount))?",
                isPresented: $showConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    let rows = model.rows(in: range)
                    Task {
                        await model.deleteBulk(rows)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onAppear {
                if let earliest = model.rows.last?.timestamp {
                    fromDate = earliest
                }
                toDate = .now
            }
        }
    }
}

// Meal row: corrected carb total (Req 3.2) + timestamp. Navigates to the
// shared meal overview (Req 3.3).
private struct MealRecordRow: View {
    let meal: DisplayMeal

    private var carbs: Int { Int(meal.displayTotalCarbsG.rounded()) }
    // Estimated plate mass (specs/ui/mass-readout): the number a kitchen
    // scale can validate, alongside the carb figure it cannot.
    private var massG: Int {
        Int(meal.record.macros.perClass.values
            .reduce(Float(0)) { $0 + $1.massG }.rounded())
    }

    var body: some View {
        TimelineRow(glyph: "fork.knife", glyphTint: Color.textSecondary, timestamp: meal.record.createdAt) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(carbs) g carbs")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Color.textPrimary)
                Text("≈ \(massG) g")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.textSecondary)
            }
        } trailing: {
            if meal.isCorrected {
                CorrectedMarker(palette: .grouped, identifier: "records.row.meal.corrected")
            }
        }
        .accessibilityIdentifier("records.row.meal")
    }
}

// Insulin row: units + bolus/basal (Req 3.2). No navigation (Req 3.3).
private struct InsulinRecordRow: View {
    let entry: InsulinEntry

    var body: some View {
        TimelineRow(
            glyph: "syringe",
            glyphTint: entry.kind == .basal ? Color.seriesInsulinBasal : Color.seriesInsulinBolus,
            timestamp: entry.timestamp
        ) {
            recordRowBody(
                headline: "\(Int(entry.units.rounded())) U",
                subheadline: entry.kind == .bolus ? "Bolus" : "Basal"
            )
        }
        .accessibilityIdentifier("records.row.insulin")
    }
}

// Glucose row: mmol/L (Req 3.2, metric-only). Read-only — no navigation, no
// delete (Req 3.5).
//
// Both provenances are listed and both are labelled (fingerprick-glucose
// Reqs 4.3, 6.1). The swipe gesture, the ordering and the bulk actions are
// untouched: a blood reading is deleted by exactly the gestures a sensor
// reading is, which is why Req 6.1 needed no code at all.
private struct GlucoseRecordRow: View {
    let reading: GlucoseRow

    var body: some View {
        TimelineRow(
            glyph: "drop.fill",
            // The Graph's two glucose series, in the same two colours, so a
            // marker there and a row here are recognisably the same reading.
            glyphTint: reading.provenance == .blood
                ? Color.seriesGlucoseBlood : Color.seriesGlucose,
            timestamp: reading.timestamp
        ) {
            recordRowBody(
                headline: String(format: "%.1f mmol/L", reading.mmolL),
                subheadline: reading.provenanceLabel
            )
        }
        .accessibilityIdentifier("records.row.glucose")
    }
}

// Intake row: manual/quick-add carbs + type label (manual-carb-intake
// Req 6.1). Outside selection mode the containing button opens the shared
// detail/editor (Req 7.6); swipe-to-delete stays on the list's onDelete.
private struct IntakeRecordRow: View {
    let record: IntakeRecord

    var body: some View {
        TimelineRow(glyph: "carrot", glyphTint: Color.textSecondary, timestamp: record.timestamp) {
            recordRowBody(headline: record.displayValue, subheadline: record.typeLabel)
        }
        .accessibilityIdentifier("records.row.intake")
    }
}

// Activity row: kind label and duration (specs/data/activity-events Req 4.3).
// No navigation; deleted by the list's onDelete swipe, the same gesture the
// insulin rows use (Req 3.6). An unrecorded duration shows nothing at all
// rather than "0 min" — absent and zero are different facts (Req 1.5).
private struct ActivityRecordRow: View {
    let entry: ActivityEntry

    var body: some View {
        TimelineRow(glyph: entry.kind.symbolName, glyphTint: Color.seriesActivity, timestamp: entry.timestamp) {
            recordRowBody(
                // The kind is a word, not a number: the headline drops the
                // monospaced digits and the duration beside it takes them.
                headline: entry.kind.displayLabel,
                headlineFont: .headline,
                subheadline: entry.durationMinutes.map { "\(Int($0.rounded())) min" },
                subheadlineFont: .subheadline.monospacedDigit()
            )
        }
        .accessibilityIdentifier("records.row.activity")
    }
}

// The value+label body every non-meal Records row puts inside its
// `TimelineRow`: a prominent headline with a secondary label beside it. A nil
// `subheadline` renders nothing at all — an activity with no recorded duration
// shows the kind alone rather than "0 min" (activity-events Req 1.5).
private func recordRowBody(
    headline: String,
    headlineFont: Font = .headline.monospacedDigit(),
    subheadline: String?,
    subheadlineFont: Font = .subheadline
) -> some View {
    HStack(spacing: 8) {
        Text(headline)
            .font(headlineFont)
            .foregroundStyle(Color.textPrimary)
        if let subheadline {
            Text(subheadline)
                .font(subheadlineFont)
                .foregroundStyle(Color.textSecondary)
        }
    }
}

private func recordCountLabel(_ count: Int) -> String {
    count == 1 ? "1 record" : "\(count) records"
}
