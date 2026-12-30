import Records
import SwiftUI
import Tokens

/// Graph (records 11): glucose, carbohydrate, insulin and activity of some hours, a day, a week or
/// a month on one time axis. The chart has the page; in the Day range the `Records` button lists the day's
/// meals, intakes and doses below it. It offers no deletion and no entry (11.13).
struct GraphPage: View {
    @State private var model: GraphModel
    /// The meals whose detail is pushed, by event identity.
    @State private var meals: [UUID] = []
    @State private var showsOptions = false
    /// Whether the Day range lists the day's records below the chart. Off at every launch.
    @State private var showsRecords = false
    private let target: ClosedRange<Double>?
    /// The height of the title, the series buttons and the spaces around them at the default text size.
    private static let aboveChart = 112.0

    /// `target` is glucose's target range (11.7); the band follows a change of it (glucose 9.2).
    init(services: EntryServices, target: ClosedRange<Double>? = nil) {
        self.target = target
        _model = State(initialValue: GraphModel(database: services.database, log: services.log, target: target))
    }

    var body: some View {
        NavigationStack(path: $meals) {
            ScrollView {
                VStack(spacing: Spacing.s) {
                    range
                    seriesButtons
                    GraphChart(model: model)
                        // The chart gets the space the title and the buttons leave; the Day list,
                        // while it shows, starts below it.
                        .containerRelativeFrame(.vertical) { height, _ in
                            listsRecords ? height * 0.55 : max(height - Self.aboveChart, height * 0.75)
                        }
                        .accessibilityIdentifier("GraphChart")
                    if listsRecords {
                        dayList
                    }
                }
                .padding(.horizontal, Spacing.m)
            }
            .accessibilityIdentifier("GraphPage")
            .noteScreen("Graph")
            .navigationTitle("Graph")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: UUID.self) { MealDetailPage(meal: $0) }
        }
        .pageSheet(GraphOptionsPage.sheetName, isPresented: $showsOptions) {
            NavigationStack {
                GraphOptionsPage(model: model)
            }
            .presentationDetents([.medium, .large])
        }
        .task { await model.observe() }
        .task(id: model.period) { await model.followHours() }
        .onChange(of: target) { model.setTarget(target) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in model.refresh() }
    }

    private var listsRecords: Bool {
        showsRecords && model.period.range == .day
    }

    /// The title says which period shows and is the menu of the range (11.15).
    private var range: some View {
        Menu {
            Picker("Range", selection: Binding(get: { model.period.range }, set: { model.setRange($0) })) {
                Section {
                    ForEach([Period.Range.threeHours, .sixHours, .twelveHours], id: \.self) { Text(name(of: $0)).tag($0) }
                }
                Section {
                    ForEach([Period.Range.day, .week, .month], id: \.self) { Text(name(of: $0)).tag($0) }
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(model.title)
                    .font(.secondaryValue)
                Image(systemName: "chevron.down")
                    .font(.tag)
                    .foregroundStyle(Color.textSecondary)
            }
            .foregroundStyle(Color.textPrimary)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Range")
        .accessibilityValue("\(name(of: model.period.range)), \(model.title)")
        .accessibilityIdentifier("GraphRange")
    }

    private func name(of range: Period.Range) -> String {
        switch range {
        case .threeHours: "3 hours"
        case .sixHours: "6 hours"
        case .twelveHours: "12 hours"
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        }
    }

    private var seriesButtons: some View {
        HStack(spacing: Spacing.s) {
            SeriesButton(title: "Carbs", colour: .seriesCarbs, isOn: $model.options.carbs)
            SeriesButton(title: "Glucose", colour: .seriesGlucose, isOn: $model.options.glucose)
            SeriesButton(title: "Insulin", colour: .seriesInsulinBolus, isOn: $model.options.insulin)
            Spacer()
            if model.period.range == .day {
                SeriesButton(title: "Records", colour: nil, isOn: $showsRecords)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Previous", systemImage: "chevron.left") { model.stepPrevious() }
                .accessibilityIdentifier("GraphPrevious")
            Button("Next", systemImage: "chevron.right") { model.stepNext() }
                .disabled(model.isCurrent)
                .accessibilityIdentifier("GraphNext")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Now") { model.showCurrent() }
                .disabled(model.isCurrent)
                .accessibilityIdentifier("GraphNow")
            Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true }
                .accessibilityIdentifier("GraphOptions")
        }
    }

    /// The day's meals, intakes and doses, newest first; nothing for a day with none. A meal's row
    /// opens its detail and the others open nothing; no row has a swipe (11.12, 11.13).
    private var dayList: some View {
        VStack(spacing: 0) {
            ForEach(model.dayList) { event in
                Divider()
                row(event)
                    .padding(.vertical, Spacing.s)
                    .accessibilityIdentifier("GraphDayRow.\(event.type.rawValue)")
            }
        }
    }

    @ViewBuilder
    private func row(_ event: Event) -> some View {
        if event.type == .meal {
            Button {
                meals.append(event.id)
            } label: {
                HStack {
                    RecordRow(event)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            RecordRow(event)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Switches one series, or the Day list, on or off: prominent glass while on, a series marked
/// with its colour (`visual/components.md`, Graph metric toggles).
private struct SeriesButton: View {
    let title: String
    let colour: Color?
    @Binding var isOn: Bool

    var body: some View {
        Group {
            if isOn {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
        }
        .controlSize(.small)
        .accessibilityIdentifier("GraphSeries.\(title)")
        .accessibilityValue(isOn ? "On" : "Off")
    }

    private var button: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: Spacing.xs) {
                if let colour {
                    Circle()
                        .fill(colour)
                        .frame(width: Spacing.s, height: Spacing.s)
                }
                Text(title)
                    // The prominent glass takes the app's white tint, which hides the default label colour.
                    .foregroundStyle(isOn ? Color.surfacePrimary : Color.textPrimary)
            }
        }
    }
}
