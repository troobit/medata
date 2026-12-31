import Glucose
import MedataKit
import Navigation
import Records
import SwiftUI
import Tokens
import WidgetShared

/// Records (records 9): one timeline of everything recorded, newest first, with `cgm` readings
/// collapsed into runs and a filter by type. The list is `TimelineList`. It is also where records
/// are deleted (records 10): by a row's swipe, by marking rows in `Select`, by date, or all.
struct RecordsPage: View {
    static let editorSheet = "RecordEditor"

    /// What the editor writes through (8.1).
    let services: EntryServices

    @Environment(AppRouter.self) private var router
    /// Carries the record `Adjust` on a spoken record's card asks to edit (voice 5.1).
    @Environment(EntryPrefill.self) private var prefill: EntryPrefill?
    /// The target range a glucose row's status colour is worked out against.
    @Environment(GlucoseService.self) private var glucose
    @State private var model: RecordsModel
    /// The meals whose detail is pushed, by event identity.
    @State private var meals: [UUID] = []
    @State private var edited: Record?
    @State private var showsEditor = false
    @State private var showsDeleteByDate = false
    /// The meal or intake `Save as quick-add` is naming, and the name in its alert.
    @State private var quickAddRecord: Event?
    @State private var quickAddName = ""
    @State private var namesQuickAdd = false
    /// The deletion waiting for its confirmation, with the count the confirmation names.
    @State private var confirming: (scope: DeletionScope, count: Int)?

    init(services: EntryServices, deletion: RecordDeletion) {
        self.services = services
        _model = State(initialValue: RecordsModel(database: services.database, log: services.log, deletion: deletion))
    }

    var body: some View {
        NavigationStack(path: $meals) {
            content
                .noteScreen("Records")
                .navigationTitle("Records")
                // The types switched off, named under the title (9.2).
                .navigationSubtitle(model.hiddenLine ?? "")
                .toolbar { toolbar }
                .toolbar(model.isSelecting ? .hidden : .automatic, for: .tabBar)
                .overlay {
                    if model.isDeleting {
                        ProgressView()
                            .accessibilityIdentifier("RecordsDeleting")
                    }
                }
                .navigationDestination(for: UUID.self) { MealDetailPage(meal: $0) }
        }
        .pageSheet(Self.editorSheet, isPresented: $showsEditor) { editor }
        .pageSheet(DeleteByDatePage.sheetName, isPresented: $showsDeleteByDate) {
            NavigationStack {
                DeleteByDatePage(services: services) { delete($0) }
            }
        }
        .quickAddAlert(
            isPresented: $namesQuickAdd, name: $quickAddName,
            preset: quickAddRecord.flatMap { try? QuickAddName.preset(from: $0, name: quickAddName) }, presets: services.presets
        )
        // The action and the count, and nothing else (10.6).
        .confirmationDialog("", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            if let confirming {
                Button(EventText.deleteLabel(count: confirming.count), role: .destructive) { delete(confirming.scope) }
                    .accessibilityIdentifier("ConfirmDelete")
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete failed", isPresented: Binding(get: { model.deleteFailed }, set: { model.deleteFailed = $0 })) {}
        .task { await model.observe() }
        .onChange(of: prefill?.edit, initial: true) { openEditorIfAsked() }
        .onChange(of: router.surfaces.isEmpty) { openEditorIfAsked() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoaded && model.rows.isEmpty {
            ContentUnavailableView { Text("No records") }
                .accessibilityIdentifier("RecordsPage")
        } else {
            TimelineList(
                rows: model.rows, reachedEnd: { Task { await model.loadMore() } },
                // A single record's row is deleted from its swipe with no confirmation (10.1).
                delete: model.isSelecting ? nil : { delete($0.scope) },
                quickAdd: model.isSelecting ? nil : { nameQuickAdd($0) }
            ) { row in
                TimelineRowView(row: row, model: model, glucose: glucose, edit: edit, open: { meals.append($0) })
            }
            .ignoresSafeArea()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(model.isSelecting ? "Done" : "Select") { model.setSelecting(!model.isSelecting) }
                .accessibilityIdentifier("RecordsSelect")
        }
        ToolbarItem(placement: .primaryAction) { filter }
        if model.isSelecting {
            // Three buttons do not fit the bottom bar, which puts the last in an overflow menu.
            ToolbarItem(placement: .primaryAction) {
                Button("Select All") { Task { await model.selectAll() } }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Deselect All") { model.deselectAll() }
                    .disabled(model.markedCount == 0)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Delete (\(model.markedCount))", role: .destructive) {
                    confirming = (model.markedScope, model.markedCount)
                }
                .disabled(model.markedCount == 0)
                .accessibilityIdentifier("RecordsDeleteMarked")
            }
        } else {
            ToolbarItem(placement: .primaryAction) { menu }
        }
    }

    /// The two bulk deletions, which act on every type whatever the filter (10.4–10.6).
    private var menu: some View {
        Menu {
            Button("Delete by Date…") { showsDeleteByDate = true }
            Button("Delete All Records…", role: .destructive) {
                Task { confirming = await model.everyRecord() }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("RecordsMenu")
    }

    /// The filter menu (9.2). Its symbol is filled while any type is off.
    private var filter: some View {
        Menu {
            ForEach(RecordsModel.streams, id: \.stream) { item in
                Toggle(item.title, isOn: Binding(
                    get: { !model.filterOff.contains(item.stream) },
                    set: { model.setListed(item.stream, $0) }
                ))
            }
        } label: {
            // Only the symbol shows; the title is what VoiceOver reads.
            Label(model.filterOff.isEmpty ? "Filter" : "Filter, on", systemImage: Self.filterSymbol(anyOff: !model.filterOff.isEmpty))
        }
        .menuActionDismissBehavior(.disabled)
        .accessibilityIdentifier("RecordsFilter")
    }

    static func filterSymbol(anyOff: Bool) -> String {
        anyOff ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
    }

    /// The entry sheet on the record's own form, with no mode menu (8.1).
    @ViewBuilder
    private var editor: some View {
        if let edited, let configuration = EntryConfiguration(editing: edited) {
            NavigationStack {
                EntryPage(configuration: configuration, services: services, holdsWork: { holds in
                    router.setHoldsWork(holds, for: .pageSheet(Self.editorSheet))
                })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton()
                            .accessibilityIdentifier("EntryClose")
                    }
                }
            }
        }
    }

    /// Opens the editor on the record handed over, once nothing is presented. A record no longer stored opens nothing.
    private func openEditorIfAsked() {
        guard router.surfaces.isEmpty, let ref = prefill?.takeEdit() else { return }
        Task {
            if let record = try? await services.stored(ref) { edit(record) }
        }
    }

    private func edit(_ record: Record) {
        edited = record
        showsEditor = true
    }

    /// Presents the alert with the record's own name filled in, or empty where it has none (voice 9.1).
    private func nameQuickAdd(_ event: Event) {
        quickAddRecord = event
        quickAddName = QuickAddName.name(of: event) ?? ""
        namesQuickAdd = true
    }

    private func delete(_ scope: DeletionScope) {
        Task { await model.delete(scope) }
    }

    private func reload() {
        Task { await model.load() }
    }
}

/// One row of the timeline and what a tap on it does (9.6): a meal pushes its detail, an editable
/// record opens its editor, a run opens or closes, and any other row does nothing. In `Select` a
/// tap marks the row instead (10.2).
private struct TimelineRowView: View {
    let row: TimelineRow
    /// Read in `body`, so a row follows `Select` and its own mark without the list being rebuilt.
    let model: RecordsModel
    /// Read in `body` too, so a changed target range recolours the row (glucose 9.2). A row is
    /// given it because a hosted cell does not inherit the environment.
    let glucose: GlucoseService
    let edit: (Record) -> Void
    /// Pushes the detail of the meal with this identity.
    let open: (UUID) -> Void

    var body: some View {
        let isMarked = model.isSelecting && model.isMarked(row)
        Group {
            if let action {
                Button(action: action) {
                    label(isMarked: isMarked)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
            } else {
                label(isMarked: isMarked)
            }
        }
        .accessibilityIdentifier("RecordRow.\(kind)")
        .accessibilityValue(value(isMarked: isMarked))
    }

    private var action: (() -> Void)? {
        if model.isSelecting {
            return { model.toggleMark(row) }
        }
        switch row {
        case .record(let event) where event.type == .meal: return { open(event.id) }
        case .record(let event): return event.isEditable ? { edit(.event(event)) } : nil
        case .reading(let reading, _): return reading.isEditable ? { edit(.reading(reading)) } : nil
        case .run(let run): return { model.toggle(run) }
        }
    }

    private func label(isMarked: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            if model.isSelecting {
                Image(systemName: isMarked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isMarked ? Color.textPrimary : Color.textSecondary)
            }
            record
            if let chevron {
                Spacer()
                Image(systemName: chevron)
                    .foregroundStyle(Color.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var record: some View {
        switch row {
        case .record(let event):
            RecordRow(event)
        case .reading(let reading, let inRun):
            // The value is the shared element in its status colour (9.9).
            let line = EventText.valueLine(reading)
            RecordRow(symbol: RecordSymbol(readingKind: reading.kind), note: line.note, time: EventText.dateTime(reading.time)) {
                GlucoseValueText(line.value, status: GlucoseRules.status(reading.value, in: glucose.settings.target))
            }
            .padding(.leading, inRun ? Spacing.l : 0)
        case .run(let run):
            RecordRow(
                symbol: RecordSymbol(readingKind: RecordStream.cgm.rawValue), line: EventText.valueLine(run),
                time: EventText.dateTimes(of: run)
            )
        }
    }

    /// A meal leads to its detail, and a run opens downwards.
    private var chevron: String? {
        switch row {
        case .record(let event) where event.type == .meal: "chevron.right"
        case .run(let run): run.isOpen ? "chevron.down" : "chevron.right"
        default: nil
        }
    }

    private var kind: String {
        switch row {
        case .record(let event): event.type.rawValue
        case .reading(let reading, _): reading.kind
        case .run: "run"
        }
    }

    /// What VoiceOver adds to the row: a run's state, and in `Select` whether the row is marked.
    private func value(isMarked: Bool) -> String {
        var parts: [String] = []
        if case .run(let run) = row {
            parts.append(run.isOpen ? "Open" : "Collapsed")
        }
        if model.isSelecting {
            parts.append(isMarked ? "Marked" : "Not marked")
        }
        return parts.joined(separator: ", ")
    }
}

private extension TimelineRow {
    /// The row's own records as a deletion names them.
    var scope: DeletionScope {
        switch self {
        case .record(let event): .rows(events: [event.seq], readings: [])
        case .reading(let reading, _): .rows(events: [], readings: [reading.seq])
        case .run(let run): .rows(events: [], readings: Set(run.seqs))
        }
    }
}
