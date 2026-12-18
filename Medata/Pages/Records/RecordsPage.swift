import Navigation
import Records
import SwiftUI
import Tokens

/// Records: every record of the types switched on in the filter, newest first, with `cgm` readings
/// collapsed into runs (records 9). A meal row opens meal detail, an editable row opens its editor
/// and a run opens in place (9.6).
struct RecordsPage: View {
    private static let editorSheet = "RecordEditor"

    private let entry: EntryContext
    private let glucoseValue: (Reading) -> Text
    @State private var model: RecordsModel
    @State private var path: [MealDetailLink] = []
    @State private var edited: EntryConfiguration.Record?
    @State private var showsEditor = false

    /// `glucoseValue` draws a reading's value; glucose will supply one in its status colour (9.9).
    init(entry: EntryContext, glucoseValue: @escaping (Reading) -> Text = RecordRow.plainGlucose) {
        self.entry = entry
        self.glucoseValue = glucoseValue
        _model = State(initialValue: RecordsModel(log: entry.log))
    }

    var body: some View {
        NavigationStack(path: $path) {
            TimelineList(rows: model.rows, content: row, action: action, nearEnd: loadMore)
                .ignoresSafeArea()
                .overlay {
                    if model.isLoaded && model.rows.isEmpty {
                        ContentUnavailableView { Text("No records") }
                    }
                }
                .navigationTitle("Records")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { filterMenu }
                }
                .navigationDestination(for: MealDetailLink.self) { MealDetailPage(meal: $0.meal) }
        }
        .pageSheet(Self.editorSheet, isPresented: $showsEditor) { editor }
        .task { model.start() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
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

    /// A row, known to the UI tests as `RecordRow.<table>.<seq>`.
    private func row(_ row: TimelineRow) -> some View {
        HStack {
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
    }

    /// What a tap on a row does outside `Select` (9.6): a meal pushes meal detail, an editable record
    /// opens its editor, a run opens or closes; any other row opens nothing.
    private func action(_ row: TimelineRow) -> (() -> Void)? {
        switch row {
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

    private func chevron(_ row: TimelineRow) -> String? {
        switch row {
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
