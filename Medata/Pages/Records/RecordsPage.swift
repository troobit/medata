import Navigation
import Records
import SwiftUI
import Tokens

/// Records (records 9): one timeline of everything recorded, newest first, with `cgm` readings
/// collapsed into runs and a filter by type. The list is `TimelineList`.
struct RecordsPage: View {
    static let editorSheet = "RecordEditor"

    /// What the editor writes through (8.1).
    let services: EntryServices

    @Environment(AppRouter.self) private var router
    @State private var model: RecordsModel
    /// The meals whose detail is pushed, by event identity.
    @State private var meals: [UUID] = []
    @State private var edited: Record?
    @State private var showsEditor = false

    init(services: EntryServices) {
        self.services = services
        _model = State(initialValue: RecordsModel(database: services.database, log: services.log))
    }

    var body: some View {
        NavigationStack(path: $meals) {
            content
                .navigationTitle("Records")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) { filter }
                }
                .navigationDestination(for: UUID.self) { MealDetailPage(meal: $0) }
        }
        .pageSheet(Self.editorSheet, isPresented: $showsEditor) { editor }
        .task { await model.observe() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoaded && model.rows.isEmpty {
            ContentUnavailableView { Text("No records") }
                .accessibilityIdentifier("RecordsPage")
        } else {
            TimelineList(rows: model.rows, reachedEnd: { Task { await model.loadMore() } }) { row in
                TimelineRowView(row: row, toggle: model.toggle, edit: edit, open: { meals.append($0) })
            }
            .ignoresSafeArea()
        }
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

    private func edit(_ record: Record) {
        edited = record
        showsEditor = true
    }

    private func reload() {
        Task { await model.load() }
    }
}

/// One row of the timeline and what a tap on it does (9.6): a meal pushes its detail, an editable
/// record opens its editor, a run opens or closes, and any other row does nothing.
private struct TimelineRowView: View {
    let row: TimelineRow
    let toggle: (Run) -> Void
    let edit: (Record) -> Void
    /// Pushes the detail of the meal with this identity.
    let open: (UUID) -> Void

    var body: some View {
        switch row {
        case .record(let event) where event.type == .meal:
            Button { open(event.id) } label: {
                HStack {
                    RecordRow(event)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("RecordRow.meal")
        case .record(let event):
            tappable(event.isEditable ? { edit(.event(event)) } : nil) { RecordRow(event) }
                .accessibilityIdentifier("RecordRow.\(event.type.rawValue)")
        case .reading(let reading, let inRun):
            tappable(reading.isEditable ? { edit(.reading(reading)) } : nil) {
                // Glucose's value in its status colour replaces this text once glucose is built (9.9).
                RecordRow(
                    symbol: RecordSymbol(readingKind: reading.kind), line: EventText.valueLine(reading),
                    time: EventText.dateTime(reading.time)
                )
            }
            .padding(.leading, inRun ? Spacing.l : 0)
            .accessibilityIdentifier("RecordRow.\(reading.kind)")
        case .run(let run):
            Button { toggle(run) } label: {
                HStack {
                    RecordRow(
                        symbol: RecordSymbol(readingKind: Records.Stream.cgm.rawValue),
                        line: EventText.valueLine(run),
                        time: EventText.dateTimes(of: run)
                    )
                    Spacer()
                    Image(systemName: run.isOpen ? "chevron.down" : "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("RecordRow.run")
            .accessibilityValue(run.isOpen ? "Open" : "Collapsed")
        }
    }

    @ViewBuilder
    private func tappable<Label: View>(_ action: (() -> Void)?, @ViewBuilder label: () -> Label) -> some View {
        if let action {
            Button(action: action) {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
        } else {
            label()
        }
    }
}
