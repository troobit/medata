import MedataKit
import Navigation
import Records
import SwiftUI
import Tokens

/// Records: every record of the types switched on in the filter, newest first, with `cgm` readings
/// collapsed into runs (records 9). A meal row opens meal detail, an editable row opens its editor
/// and a run opens in place (9.6). It is also where records are deleted: by swipe, by `Select`, by
/// date and all at once (10.1–10.6).
struct RecordsPage: View {
    private static let editorSheet = "RecordEditor"
    private static let deleteByDateSheet = "DeleteByDate"

    private let entry: EntryContext
    private let glucoseValue: (Reading) -> Text
    @State private var model: RecordsModel
    @State private var path: [MealDetailLink] = []
    @State private var edited: EntryConfiguration.Record?
    @State private var showsEditor = false
    @State private var showsDeleteByDate = false
    /// The deletion waiting for its confirmation.
    @State private var pending: PendingDeletion?
    @State private var confirming = false

    /// `glucoseValue` draws a reading's value; glucose will supply one in its status colour (9.9).
    init(entry: EntryContext, deletion: RecordDeletion, glucoseValue: @escaping (Reading) -> Text = RecordRow.plainGlucose) {
        self.entry = entry
        self.glucoseValue = glucoseValue
        _model = State(initialValue: RecordsModel(log: entry.log, deletion: deletion))
    }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineList(rows: model.rows, marked: marked, content: row, action: action, delete: swipeDelete, nearEnd: loadMore)
                .ignoresSafeArea()
                .overlay {
                    if model.isLoaded && model.rows.isEmpty {
                        ContentUnavailableView { Text("No records") }
                    }
                }
                .overlay {
                    if model.isDeleting {
                        ProgressView()
                            .controlSize(.large)
                    }
                }
                .navigationTitle("Records")
                .toolbar { toolbar }
                .toolbar(model.isSelecting ? .hidden : .visible, for: .tabBar)
                .navigationDestination(for: MealDetailLink.self) { MealDetailPage(meal: $0.meal) }
        }
        .pageSheet(Self.editorSheet, isPresented: $showsEditor) { editor }
        .pageSheet(Self.deleteByDateSheet, isPresented: $showsDeleteByDate) {
            DeleteByDatePage(model: model) { scope in
                showsDeleteByDate = false
                Task { await model.delete(scope) }
            }
        }
        .confirmationDialog(pending.map { EventText.deleteLabel(count: $0.count) } ?? "", isPresented: $confirming, titleVisibility: .hidden, presenting: pending) { pending in
            Button(EventText.deleteLabel(count: pending.count), role: .destructive) {
                Task { await model.delete(pending.scope) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete failed", isPresented: $model.deleteFailed) {
            Button("OK") {}
        }
        .task { model.start() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    /// Outside `Select`: `Select`, the filter and the `⋯` menu. In `Select`: `Select All` or
    /// `Deselect All`, the filter, `Done`, and `Delete (n)` in the bottom bar (10.2, 10.3).
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                if model.markCount == 0 {
                    Button("Select All") { Task { await model.markAll() } }
                } else {
                    Button("Deselect All") { model.deselectAll() }
                }
            }
            ToolbarItem(placement: .primaryAction) { filterMenu }
            ToolbarItem(placement: .primaryAction) {
                Button("Done") { model.setSelecting(false) }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Delete (\(model.markCount))", role: .destructive) {
                    confirm(PendingDeletion(scope: model.markedScope, count: model.markCount))
                }
                .disabled(model.markCount == 0)
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button("Select") { model.setSelecting(true) }
            }
            ToolbarItem(placement: .primaryAction) { filterMenu }
            ToolbarItem(placement: .primaryAction) { moreMenu }
        }
    }

    /// `Delete by Date…` and `Delete All Records…`, which act on every type whatever the filter
    /// (10.4–10.6).
    private var moreMenu: some View {
        Menu {
            Button("Delete by Date…") { showsDeleteByDate = true }
            Button("Delete All Records…", role: .destructive) {
                Task {
                    if let counted = await model.countAll() {
                        confirm(counted)
                    }
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("RecordsMore")
    }

    /// The filter, whose symbol is filled while any type is off (9.2).
    private var filterMenu: some View {
        Menu {
            ForEach(RecordsModel.filterItems) { item in
                Toggle(item.title, isOn: Binding { model.isListed(item.stream) } set: { model.setListed(item.stream, $0) })
            }
        } label: {
            // The title is not drawn; it says what the filled symbol shows. A toolbar menu passes on
            // its label's title but not an accessibility value.
            if model.filterOff.isEmpty {
                Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
            } else {
                Label("Filtered", systemImage: "line.3.horizontal.decrease.circle.fill")
            }
        }
        .accessibilityIdentifier("RecordsFilter")
    }

    /// The editor of 8.1: the record's own form, with no mode menu, preset list or preset action.
    @ViewBuilder
    private var editor: some View {
        if let edited {
            NavigationStack {
                EntryPage(configuration: EntryConfiguration(editing: edited), context: entry, surface: .pageSheet(Self.editorSheet))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CloseButton()
                                .accessibilityIdentifier("EntryClose")
                        }
                    }
            }
        }
    }

    /// The rows shown marked while `Select` is on.
    private var marked: Set<TimelineRow.ID>? {
        guard model.isSelecting else { return nil }
        return Set(model.rows.filter(model.isMarked).map(\.id))
    }

    /// A row, known to the UI tests as `RecordRow.<table>.<seq>`. In `Select` it leads with its mark.
    private func row(_ row: TimelineRow) -> some View {
        let isMarked = model.isSelecting && model.isMarked(row)
        return HStack {
            if model.isSelecting {
                Image(systemName: isMarked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isMarked ? Color.medataAccent : Color.textSecondary)
                    .accessibilityHidden(true)
            }
            switch row {
            case .record(let event):
                RecordRow(event)
            case .reading(let reading, let inRun):
                RecordRow(reading, glucoseValue: glucoseValue)
                    .padding(.leading, inRun ? Spacing.l : 0)
            case .run(let run):
                RecordRow(run)
            }
            Spacer(minLength: Spacing.s)
            if let chevron = chevron(row) {
                Image(systemName: chevron)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier(row))
        .accessibilityAddTraits(action(row) == nil ? [] : .isButton)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
    }

    /// What a tap on a row does. In `Select` it marks or unmarks the row (10.2). Outside it (9.6): a
    /// meal pushes meal detail, an editable record opens its editor, a run opens or closes; any other
    /// row opens nothing.
    private func action(_ row: TimelineRow) -> (() -> Void)? {
        if model.isSelecting {
            return { model.toggleMark(row) }
        }
        return switch row {
        case .record(let event) where event.type == .meal:
            { path.append(MealDetailLink(meal: event.id)) }
        case .record(let event) where event.isEditable:
            { openEditor(.event(event)) }
        case .reading(let reading, _) where reading.isEditable:
            { openEditor(.reading(reading)) }
        case .run(let run):
            { model.toggle(run) }
        default:
            nil
        }
    }

    /// A single record's `Delete`, which deletes it with no confirmation; a run has none (10.1).
    private func swipeDelete(_ row: TimelineRow) -> (() -> Void)? {
        let scope: DeletionScope
        switch row {
        case .record(let event): scope = .rows(events: [event.seq], readings: [])
        case .reading(let reading, _): scope = .rows(events: [], readings: [reading.seq])
        case .run: return nil
        }
        return { Task { await model.delete(scope) } }
    }

    private func confirm(_ deletion: PendingDeletion) {
        pending = deletion
        confirming = true
    }

    private func chevron(_ row: TimelineRow) -> String? {
        guard !model.isSelecting else { return nil }
        return switch row {
        case .record(let event) where event.type == .meal: "chevron.right"
        case .run(let run): run.isOpen ? "chevron.up" : "chevron.down"
        default: nil
        }
    }

    private func identifier(_ row: TimelineRow) -> String {
        switch row.id {
        case .event(let seq): "RecordRow.event.\(seq)"
        case .reading(let seq): "RecordRow.reading.\(seq)"
        case .run(let seq): "RecordRow.run.\(seq)"
        }
    }

    private func openEditor(_ record: EntryConfiguration.Record) {
        edited = record
        showsEditor = true
    }

    private func loadMore() {
        Task { await model.loadMore() }
    }

    private func reload() {
        Task { await model.reload() }
    }
}
