import Charts
import Records
import SwiftUI
import Tokens

/// The chart of one period (records 11.1–11.9, 11.11). Swift Charts draws the axes, the target
/// rectangle, activity, the carbohydrate bars, the `bgl` markers and the insulin strip; the `cgm`
/// line is the model's one path, drawn over the plot through one affine transform. Everything
/// drawn is read from what the model stored. The latest `cgm` reading is marked with its value and
/// time; dragging the mark along the line reads any other, and it stays where it is let go.
struct GraphChart: View {
    let model: GraphModel

    /// The y domain runs this far past the top of the glucose axis, which leaves a strip above
    /// the plot for the insulin markers, clear of the glucose line (11.5).
    private static let strip = 1.16
    /// Where in that strip the markers sit.
    private static let stripCentre = 1.08

    var body: some View {
        let (series, options, period) = (model.series, model.options, model.period.interval)
        let top = series.glucoseMaximum

        Chart {
            // Activity is drawn first, behind the other series (11.6).
            ForEach(Array(series.activitySpans.enumerated()), id: \.offset) { _, span in
                RectangleMark(xStart: .value("Activity start", span.start), xEnd: .value("Activity end", span.end))
                    .foregroundStyle(Color.bandActivity)
            }
            ForEach(Array(series.activityMarkers.enumerated()), id: \.offset) { _, time in
                RuleMark(x: .value("Activity", time))
                    .foregroundStyle(Color.seriesActivity)
            }
            if options.targetBand, let target = series.target {
                RectangleMark(yStart: .value("Target from", target.lowerBound), yEnd: .value("Target to", min(target.upperBound, top)))
                    .foregroundStyle(Color.bandTarget)
            }
            if options.insulin {
                // Each dose's insulin on board, behind the bars and the readings. One series each, so
                // the areas lie over one another; the greatest dose reaches half the axis (11.5).
                ForEach(Array(series.insulinAreas.enumerated()), id: \.offset) { index, area in
                    ForEach(area.points, id: \.time) { point in
                        AreaMark(
                            x: .value("Time", point.time), yStart: .value("Zero", 0.0),
                            yEnd: .value("On board", point.units / series.unitsMaximum * top / 2), series: .value("Dose", index)
                        )
                    }
                    .foregroundStyle(area.kind == InsulinKind.basal.rawValue ? Color.areaInsulinBasal : Color.areaInsulinBolus)
                }
            }
            if options.carbs {
                // Scaled to the glucose axis, whose labels carry the grams in the bars' colour (11.4).
                ForEach(series.bars) { bar in
                    BarMark(
                        x: .value("Time", bar.time), yStart: .value("Zero", 0.0),
                        yEnd: .value("Carbs", bar.grams / series.gramsMaximum * top), width: .fixed(Spacing.xs)
                    )
                    .foregroundStyle(Color.seriesCarbs)
                }
            }
            if options.glucose {
                // Their own dashed line, never the cgm line (11.3).
                ForEach(Array(series.bgl.enumerated()), id: \.offset) { _, reading in
                    if series.joinsBgl {
                        LineMark(x: .value("Time", reading.time), y: .value("bgl", reading.value))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(Color.seriesGlucoseBgl)
                    }
                    PointMark(x: .value("Time", reading.time), y: .value("bgl", reading.value))
                        .symbol(.diamond)
                        .symbolSize(40)
                        .foregroundStyle(Color.seriesGlucoseBgl)
                }
            }
            if options.insulin {
                ForEach(Array(series.insulin.enumerated()), id: \.offset) { index, dose in
                    PointMark(x: .value("Time", dose.time), y: .value("Insulin", top * Self.stripCentre))
                        .symbol(.triangle)
                        .symbolSize(50)
                        .foregroundStyle(dose.kind == InsulinKind.basal.rawValue ? Color.seriesInsulinBasal : Color.seriesInsulinBolus)
                        .annotation(position: index.isMultiple(of: 2) ? .top : .bottom, spacing: 2) {
                            // Up to a day each marker carries its units (11.5), above and below in
                            // turn, so those of doses close together stay apart.
                            if model.isWithinADay, let units = dose.units {
                                Text(EventText.units(units))
                                    .font(.tag)
                                    .foregroundStyle(Color.textSecondary)
                            }
                        }
                }
            }
        }
        .chartXScale(domain: period.start...period.end)
        .chartYScale(domain: 0...(top * Self.strip))
        .chartXAxis { timeAxis }
        .chartYAxis {
            // One column on the left for both scales, so the plot keeps the width: glucose in the
            // label colour, and grams in the bars' colour at half and all of the grams maximum.
            let glucose = Array(stride(from: 0, through: top, by: top > 12 ? 4 : 2))
            let grams = options.carbs ? [top / 2, top] : []
            AxisMarks(position: .leading, values: Set(glucose + grams).sorted()) { value in
                if let y = value.as(Double.self) {
                    if glucose.contains(y) {
                        AxisGridLine()
                    }
                    AxisValueLabel {
                        VStack(alignment: .trailing, spacing: 0) {
                            if glucose.contains(y) {
                                Text(y.formatted())
                            }
                            if grams.contains(y) {
                                Text("\(Int((y / top * series.gramsMaximum).rounded())) g")
                                    .foregroundStyle(Color.seriesCarbs)
                            }
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if options.glucose, let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    cgmLine(proxy, plot: plot, top: top)
                    MarkedReading(model: model, plot: plot, proxy: proxy)
                }
            }
            .coordinateSpace(.named(MarkedReading.space))
        }
        .overlay {
            if model.isLoaded && !series.hasGlucose {
                Text("no glucose data")
                    .font(.secondaryValue)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("GraphNoGlucose")
            }
        }
    }

    /// The path is in seconds from the period's start and mmol/L; one transform puts it on the plot.
    private func cgmLine(_ proxy: ChartProxy, plot: CGRect, top: Double) -> some View {
        let period = model.period.interval
        let left = proxy.position(forX: period.start) ?? 0
        let right = proxy.position(forX: period.end) ?? plot.width
        let bottom = proxy.position(forY: 0.0) ?? plot.height
        let topEdge = proxy.position(forY: top) ?? 0
        let transform = CGAffineTransform(
            a: (right - left) / period.duration, b: 0, c: 0, d: (topEdge - bottom) / top,
            tx: plot.minX + left, ty: plot.minY + bottom
        )
        return model.cgmPath.applying(transform)
            .stroke(Color.seriesGlucose, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    @AxisContentBuilder
    private var timeAxis: some AxisContent {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IE"))
        let time = style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        switch model.period.range {
        case .threeHours, .sixHours, .twelveHours:
            // Every half hour, hour or two hours.
            AxisMarks(values: model.period.marks(every: (model.period.range.hours ?? 3) * 10)) {
                AxisGridLine()
                AxisValueLabel(format: time)
            }
        case .day:
            AxisMarks(values: .stride(by: .hour, count: 6)) {
                AxisGridLine()
                AxisValueLabel(format: time)
            }
        case .week:
            AxisMarks(values: .stride(by: .day)) {
                AxisGridLine()
                AxisValueLabel(format: style.weekday(.abbreviated))
            }
        case .month:
            AxisMarks(values: .stride(by: .day, count: 7)) {
                AxisGridLine()
                AxisValueLabel(format: style.day().month(.abbreviated))
            }
        }
    }
}

/// The marked `cgm` reading (11.2). A view of its own, since a drag then redraws the mark alone: a
/// month's chart takes several frames to build.
private struct MarkedReading: View {
    let model: GraphModel
    let plot: CGRect
    let proxy: ChartProxy

    static let space = "GraphChart"

    var body: some View {
        if let reading = marked, let x = proxy.position(forX: reading.time), let y = proxy.position(forY: reading.value) {
            drawn(reading, at: CGPoint(x: plot.minX + x, y: plot.minY + y))
        }
    }

    /// The `cgm` reading the mark was dragged to, or the latest one where none was or its reading
    /// has left the period.
    private var marked: GraphData.Point? {
        guard let time = draggedTo else { return model.series.cgm.last?.last }
        return nearest(to: time)
    }

    private var draggedTo: Date? {
        model.mark.time.flatMap { model.period.interval.contains($0) ? $0 : nil }
    }

    /// Whether the line comes down to the latest reading, from about half an hour before it.
    private var isFalling: Bool {
        guard let last = model.series.cgm.last, let end = last.last, let before = last.suffix(7).first else { return false }
        return before.value > end.value
    }

    private func nearest(to time: Date) -> GraphData.Point? {
        model.series.cgm.joined().min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }

    /// A dot on the reading and a bubble above it with its value and time, kept inside the plot. At
    /// the latest reading the bubble lies over what came before, so it goes below a falling line.
    /// A drag that starts on either moves the mark; elsewhere the page scrolls as before.
    private func drawn(_ reading: GraphData.Point, at point: CGPoint) -> some View {
        // Wide enough for the label, which carries the date in the Week and Month ranges.
        let bubble = CGSize(width: model.isWithinADay ? 96 : 150, height: 24)
        let below = draggedTo == nil && isFalling && point.y + bubble.height * 1.5 <= plot.maxY
        let centre = CGPoint(
            x: min(max(point.x, plot.minX + bubble.width / 2), max(plot.maxX - bubble.width / 2, plot.minX + bubble.width / 2)),
            y: below ? point.y + bubble.height : max(point.y - bubble.height, plot.minY + bubble.height / 2)
        )
        return ZStack {
            Circle()
                .fill(Color.seriesGlucose)
                .frame(width: Spacing.s, height: Spacing.s)
                // A finger-sized target around the dot.
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .position(point)
            Text(label(reading))
                .font(.tag.monospacedDigit())
                .foregroundStyle(Color.textPrimary)
                .frame(width: bubble.width, height: bubble.height)
                .background(Color.surfaceElevated, in: .capsule)
                .overlay(Capsule().stroke(Color.seriesGlucose, lineWidth: 1))
                .contentShape(.capsule)
                .position(centre)
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { drag in
                    // The reading's own time, not the finger's, so a later reading cannot take the mark.
                    guard let time = proxy.value(atX: drag.location.x - plot.minX, as: Date.self) else { return }
                    model.mark.time = nearest(to: time)?.time
                }
        )
    }

    /// `6.4 · 14:05`, with the date in the Week and Month ranges. A reading drawn at the top of a fixed
    /// axis may be above it (11.9), so its value is given as at least that.
    private func label(_ reading: GraphData.Point) -> String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_IE"))
        let time = style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let clipped = model.options.axis != .automatic && reading.value >= model.series.glucoseMaximum
        let value = (clipped ? "≥ " : "") + reading.value.formatted(.number.precision(.fractionLength(1)))
        return "\(value) · \(reading.time.formatted(model.isWithinADay ? time : time.day().month(.abbreviated)))"
    }
}
