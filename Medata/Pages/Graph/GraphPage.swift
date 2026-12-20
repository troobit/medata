import Records
import SwiftUI
import Tokens

/// Graph (records 11): glucose, carbohydrate, insulin and activity of one day, week or month on
/// one time axis. In the Day range the day's meals, intakes and doses are listed below the chart.
/// It offers no deletion and no entry (11.13).
struct GraphPage: View {
    @State private var model: GraphModel
    /// The meals whose detail is pushed, by event identity.
    @State private var meals: [UUID] = []
    @State private var showsOptions = false
    private let target: ClosedRange<Double>?

    /// `target` is glucose's target range, absent until glucose gives one (11.7). A new one is
    /// passed to the model as it changes.
    init(services: EntryServices, target: ClosedRange<Double>? = nil) {
        self.target = target
        _model = State(initialValue: GraphModel(database: services.database, log: services.log, target: target))
    }

    var body: some View {
        NavigationStack(path: $meals) {
            ScrollView {
                VStack(spacing: Spacing.m) {
                    range
                    Text(model.title)
                        .font(.secondaryValue)
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityIdentifier("GraphPeriod")
                    seriesButtons
                    GraphChart(model: model)
                        // The chart gets the space; the Day list starts below it.
                        .containerRelativeFrame(.vertical) { height, _ in height * (model.period.range == .day ? 0.55 : 0.75) }
                        .accessibilityIdentifier("GraphChart")
                    if model.period.range == .day {
                        dayList
                    }
                }
                .padding(.horizontal, Spacing.m)
            }
            .accessibilityIdentifier("GraphPage")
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
        .onChange(of: target) { _, target in model.target = target }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in model.refresh() }
    }

    private var range: some View {
        Picker("Range", selection: Binding(get: { model.period.range }, set: { model.setRange($0) })) {
            Text("Day").tag(Period.Range.day)
            Text("Week").tag(Period.Range.week)
            Text("Month").tag(Period.Range.month)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("GraphRange")
    }

    private var seriesButtons: some View {
        HStack(spacing: Spacing.s) {
            SeriesButton(title: "Carbs", colour: .seriesCarbs, isOn: $model.options.carbs)
            SeriesButton(title: "Glucose", colour: .seriesGlucose, isOn: $model.options.glucose)
            SeriesButton(title: "Insulin", colour: .seriesInsulinBolus, isOn: $model.options.insulin)
            Spacer()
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
            Button("Today") { model.showCurrent() }
                .disabled(model.isCurrent)
                .accessibilityIdentifier("GraphToday")
            Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true }
                .accessibilityIdentifier("GraphOptions")
        }
    }

    /// The day's meals, intakes and doses, newest first. A meal's row opens its detail and the
    /// others open nothing; no row has a swipe (11.12, 11.13).
    @ViewBuilder
    private var dayList: some View {
        if !model.isLoaded {
            EmptyView()
        } else if model.dayList.isEmpty {
            ContentUnavailableView { Text("No records") }
                .accessibilityIdentifier("GraphDayEmpty")
        } else {
            VStack(spacing: 0) {
                ForEach(model.dayList) { event in
                    Divider()
                    row(event)
                        .padding(.vertical, Spacing.s)
                        .accessibilityIdentifier("GraphDayRow.\(event.type.rawValue)")
                }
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

/// Switches one series on or off: prominent glass while on, marked with the series colour
/// (`visual/components.md`, Graph metric toggles).
private struct SeriesButton: View {
    let title: String
    let colour: Color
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
                Circle()
                    .fill(colour)
                    .frame(width: Spacing.s, height: Spacing.s)
                Text(title)
                    // The prominent glass takes the app's white tint, which hides the default label colour.
                    .foregroundStyle(isOn ? Color.surfacePrimary : Color.textPrimary)
            }
        }
    }
}
