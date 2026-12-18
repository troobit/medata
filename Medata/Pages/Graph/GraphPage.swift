import Records
import SwiftUI
import Tokens

/// The Graph: one day, week or month of glucose, carbohydrate, insulin and activity on one time axis,
/// with the day's meals, intakes and doses listed below the chart in the Day range (records 11). It
/// offers no deletion and no entry (11.13).
struct GraphPage: View {
    private static let optionsSheet = "GraphOptions"

    @State private var model: GraphModel
    @State private var path: [MealDetailLink] = []
    @State private var showsOptions = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// `target` is glucose's target range; glucose will supply it, and until then there is none (11.7).
    init(log: EventLog, target: ClosedRange<Double>? = nil) {
        _model = State(initialValue: GraphModel(log: log, target: target))
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: Spacing.m) {
                    if verticalSizeClass == .compact {
                        // Landscape: the controls share one row, so the chart keeps the height left.
                        HStack(spacing: Spacing.m) {
                            rangePicker
                            seriesButtons
                        }
                        chart
                    } else {
                        rangePicker
                        chart
                        seriesButtons
                    }
                    dayList
                }
                .padding(Spacing.m)
            }
            .accessibilityIdentifier("GraphPage")
            .navigationTitle("Graph")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .navigationDestination(for: MealDetailLink.self) { MealDetailPage(meal: $0.meal) }
        }
        .pageSheet(Self.optionsSheet, isPresented: $showsOptions) { GraphOptionsPage(model: model) }
        .task { model.start() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in recalendar() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in recalendar() }
    }

    /// Previous and next, the period showing, and `Today` (11.10).
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Previous", systemImage: "chevron.left") { Task { await model.showPrevious() } }
                .accessibilityIdentifier("GraphPrevious")
            Button("Next", systemImage: "chevron.right") { Task { await model.showNext() } }
                .disabled(model.isCurrent)
                .accessibilityIdentifier("GraphNext")
        }
        ToolbarItem(placement: .principal) {
            // A week's title is the longest; it shrinks rather than lose its year.
            Text(EventText.title(model.period))
                .font(.row)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("GraphPeriod")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Today") { Task { await model.showToday() } }
                .disabled(model.isCurrent)
                .accessibilityIdentifier("GraphToday")
        }
    }

    /// `Day`, `Week` and `Month` (11.1).
    private var rangePicker: some View {
        Picker("Range", selection: Binding { model.period.range } set: { range in Task { await model.setRange(range) } }) {
            Text("Day").tag(Period.Range.day)
            Text("Week").tag(Period.Range.week)
            Text("Month").tag(Period.Range.month)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityIdentifier("GraphRange")
    }

    /// The chart gets the space: half the screen's height in portrait, most of it in landscape. With
    /// no glucose reading in the period it says so over the other series (11.11).
    private var chart: some View {
        Group {
            if let shown = model.shown {
                GraphChart(
                    shown: shown, showsCarbs: model.showsCarbs, showsGlucose: model.showsGlucose, showsInsulin: model.showsInsulin,
                    showsTarget: model.showsTarget, calendar: model.calendar
                )
                .accessibilityIdentifier("GraphChart")
                .overlay {
                    // Outside the chart's identifier, which would otherwise replace the label's.
                    if !shown.series.hasGlucose {
                        Text("no glucose data")
                            .font(.metadata)
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("GraphNoGlucose")
                    }
                }
            } else {
                ProgressView()
            }
        }
        .containerRelativeFrame(.vertical) { length, _ in length * (verticalSizeClass == .compact ? 0.65 : 0.5) }
    }

    /// The carbohydrate, glucose and insulin series on and off, and the options sheet, which holds
    /// the same switches (11.8).
    private var seriesButtons: some View {
        HStack(spacing: Spacing.s) {
            SeriesButton(title: "Carbs", tint: Color.seriesCarbs, isOn: $model.showsCarbs)
                .accessibilityIdentifier("GraphSeries.carbs")
            SeriesButton(title: "Glucose", tint: Color.seriesGlucose, isOn: $model.showsGlucose)
                .accessibilityIdentifier("GraphSeries.glucose")
            SeriesButton(title: "Insulin", tint: Color.seriesInsulinBolus, isOn: $model.showsInsulin)
                .accessibilityIdentifier("GraphSeries.insulin")
            Button("Options", systemImage: "slider.horizontal.3") { showsOptions = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .controlSize(.small)
                .accessibilityIdentifier("GraphOptions")
        }
    }

    /// In the Day range, the day's meals, intakes and doses, newest first. A meal row opens meal
    /// detail; no other row has an action, and no row has a swipe (11.12, 11.13).
    @ViewBuilder
    private var dayList: some View {
        if let shown = model.shown, shown.period.range == .day {
            if shown.dayList.isEmpty {
                ContentUnavailableView { Text("No records") }
                    .accessibilityIdentifier("GraphDayListEmpty")
            } else {
                LazyVStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(shown.dayList) { event in
                        dayRow(event)
                            .accessibilityIdentifier("GraphDayRow.\(event.seq)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func dayRow(_ event: Event) -> some View {
        if event.type == .meal {
            Button {
                path.append(MealDetailLink(meal: event.id))
            } label: {
                HStack {
                    RecordRow(event)
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            RecordRow(event)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recalendar() {
        Task { await model.recalendar() }
    }
}

/// A series switch: neutral glass while off, prominent glass while on, marked with the series'
/// colour (`visual/components.md`, Graph metric toggles).
private struct SeriesButton: View {
    let title: String
    let tint: Color
    @Binding var isOn: Bool

    var body: some View {
        let button = Button { isOn.toggle() } label: {
            Label {
                Text(title)
                    .foregroundStyle(isOn ? Color.labelOnNeutralProminent : Color.textPrimary)
            } icon: {
                Image(systemName: "circle.fill")
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
        }
        .controlSize(.small)
        .accessibilityAddTraits(isOn ? .isSelected : [])

        if isOn {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }
}
