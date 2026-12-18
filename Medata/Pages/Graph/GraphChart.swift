import Charts
import Records
import SwiftUI
import Tokens

/// One period's chart (records 11.1–11.7, 11.9). Swift Charts draws the axes, the target
/// rectangle, activity, the bars, `bgl` and insulin. The `cgm` line, up to 45,000 readings a month,
/// is one path drawn in the chart's overlay, mapped to the plot area by one affine transform
/// (records design, Graph: Drawing).
struct GraphChart: View {
    let shown: GraphModel.Shown
    let showsCarbs: Bool
    let showsGlucose: Bool
    let showsInsulin: Bool
    let showsTarget: Bool
    let calendar: Calendar

    /// The insulin strip above the glucose plot, as a share of the glucose axis (11.5).
    private static let strip = 0.15

    private var series: GraphSeries.Output { shown.series }
    private var interval: DateInterval { shown.period.interval }
    /// The top of the glucose axis; the insulin strip lies above it.
    private var top: Double { series.glucoseMaximum }

    var body: some View {
        Chart {
            activity
            target
            if showsCarbs {
                bars
            }
            if showsGlucose {
                bgl
                cgmPoints
            }
            if showsInsulin {
                insulin
            }
        }
        .chartXScale(domain: interval.start ... interval.end)
        .chartYScale(domain: 0 ... top * (1 + Self.strip))
        .chartXAxis {
            AxisMarks(values: xValues) { _ in
                AxisGridLine()
                AxisValueLabel(format: xFormat)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: 0, through: top, by: top > 14 ? 4 : 2))) { _ in
                AxisGridLine()
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0)))
            }
            if showsCarbs {
                // The bars are scaled to the glucose axis; this axis labels them in grams (11.4).
                AxisMarks(position: .trailing, values: [0, top / 2, top]) { value in
                    AxisValueLabel {
                        if let position = value.as(Double.self) {
                            Text("\(Int((position / top * series.gramsMaximum).rounded())) g")
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if showsGlucose, let plotFrame = proxy.plotFrame, let transform = transform(proxy, plot: geometry[plotFrame]) {
                    shown.cgmPath.applying(transform)
                        .stroke(Color.seriesGlucose, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .allowsHitTesting(false)
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .environment(\.locale, Locale(identifier: "en_IE"))
    }

    // MARK: Series

    /// Spans behind everything else, cut at the period's edges, and markers for activities with no
    /// duration (11.6).
    @ChartContentBuilder
    private var activity: some ChartContent {
        ForEach(Array(series.activitySpans.enumerated()), id: \.offset) { _, span in
            RectangleMark(
                xStart: .value("Start", span.start), xEnd: .value("End", span.end), yStart: .value("Glucose", 0.0), yEnd: .value("Glucose", top)
            )
            .foregroundStyle(Color.bandActivity)
        }
        ForEach(Array(series.activityMarkers.enumerated()), id: \.offset) { _, time in
            PointMark(x: .value("Time", time), y: .value("Glucose", 0.0))
                .symbol(.triangle)
                .foregroundStyle(Color.seriesActivity)
        }
    }

    /// The target range, while its option is on and glucose has supplied one (11.7).
    @ChartContentBuilder
    private var target: some ChartContent {
        if showsTarget, let range = series.target {
            RectangleMark(
                xStart: .value("Start", interval.start), xEnd: .value("End", interval.end), yStart: .value("Glucose", range.lowerBound),
                yEnd: .value("Glucose", range.upperBound)
            )
            .foregroundStyle(Color.bandTarget)
        }
    }

    /// One bar per meal or intake with a total, scaled from the grams axis to the glucose axis (11.4).
    private var bars: some ChartContent {
        ForEach(series.bars) { bar in
            BarMark(
                x: .value("Time", bar.time), yStart: .value("Glucose", 0.0), yEnd: .value("Glucose", bar.grams / series.gramsMaximum * top),
                width: .fixed(Spacing.xs)
            )
            .foregroundStyle(Color.seriesCarbs)
        }
    }

    /// Markers, and their own dashed line when there are two or more (11.3).
    @ChartContentBuilder
    private var bgl: some ChartContent {
        if series.bglLine {
            ForEach(Array(series.bgl.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Time", point.time), y: .value("Glucose", point.value), series: .value("Series", "bgl"))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [Spacing.xs, Spacing.xs]))
                    .foregroundStyle(Color.seriesGlucoseBgl)
            }
        }
        ForEach(Array(series.bgl.enumerated()), id: \.offset) { _, point in
            PointMark(x: .value("Time", point.time), y: .value("Glucose", point.value))
                .symbol(.diamond)
                .foregroundStyle(Color.seriesGlucoseBgl)
        }
    }

    /// `cgm` readings with a gap on both sides (11.2).
    private var cgmPoints: some ChartContent {
        ForEach(Array(shown.cgmPoints.enumerated()), id: \.offset) { _, point in
            PointMark(x: .value("Time", point.time), y: .value("Glucose", point.value))
                .symbolSize(Spacing.m)
                .foregroundStyle(Color.seriesGlucose)
        }
    }

    /// One marker per dose in the strip above the glucose plot: a circle for bolus and a square for
    /// basal, each in its colour, labelled with its units in the Day range (11.5).
    private var insulin: some ChartContent {
        ForEach(Array(series.insulin.enumerated()), id: \.offset) { _, dose in
            let basal = dose.kind == "basal"
            PointMark(x: .value("Time", dose.time), y: .value("Glucose", top * (1 + Self.strip / 2)))
                .symbol(basal ? BasicChartSymbolShape.square : .circle)
                .foregroundStyle(basal ? Color.seriesInsulinBasal : Color.seriesInsulinBolus)
                .annotation(position: .top, spacing: 0) {
                    if shown.period.range == .day, let units = dose.units {
                        Text(EventText.units(units))
                            .font(.tag)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
        }
    }

    // MARK: Axes and the cgm transform

    private var xValues: AxisMarkValues {
        switch shown.period.range {
        case .day: .stride(by: .hour, count: 6)
        case .week: .stride(by: .day)
        case .month: .stride(by: .day, count: 7)
        }
    }

    private var xFormat: Date.FormatStyle {
        switch shown.period.range {
        case .day: .dateTime.hour()
        case .week: .dateTime.weekday(.abbreviated)
        case .month: .dateTime.day()
        }
    }

    /// Maps the path's data coordinates (seconds from the period's start, mmol/L) to the plot area.
    private func transform(_ proxy: ChartProxy, plot: CGRect) -> CGAffineTransform? {
        guard interval.duration > 0, top > 0,
              let x0 = proxy.position(forX: interval.start), let x1 = proxy.position(forX: interval.end),
              let y0 = proxy.position(forY: 0.0), let y1 = proxy.position(forY: top)
        else { return nil }
        return CGAffineTransform(
            a: (x1 - x0) / interval.duration, b: 0, c: 0, d: (y1 - y0) / top, tx: plot.minX + x0, ty: plot.minY + y0
        )
    }
}
