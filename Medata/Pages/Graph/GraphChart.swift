import Charts
import Records
import SwiftUI
import Tokens

/// The chart of one period (records 11.1–11.9, 11.11). Swift Charts draws the axes, the target
/// rectangle, activity, the carbohydrate bars, the `bgl` markers and the insulin strip; the `cgm`
/// line is the model's one path, drawn over the plot through one affine transform. Everything
/// drawn is read from what the model stored.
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
            if options.carbs {
                // Scaled to the glucose axis; the trailing axis labels them in grams (11.4).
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
                ForEach(Array(series.insulin.enumerated()), id: \.offset) { _, dose in
                    PointMark(x: .value("Time", dose.time), y: .value("Insulin", top * Self.stripCentre))
                        .symbol(.triangle)
                        .symbolSize(50)
                        .foregroundStyle(dose.kind == InsulinKind.basal.rawValue ? Color.seriesInsulinBasal : Color.seriesInsulinBolus)
                        .annotation(position: .trailing, spacing: 2) {
                            // In the Day range each marker carries its units (11.5).
                            if model.period.range == .day, let units = dose.units {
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
            AxisMarks(position: .leading, values: Array(stride(from: 0, through: top, by: top > 12 ? 4 : 2))) {
                AxisGridLine()
                AxisValueLabel()
            }
            if options.carbs {
                AxisMarks(position: .trailing, values: [top / 2, top]) { value in
                    AxisValueLabel {
                        if let y = value.as(Double.self) {
                            Text("\(Int((y / top * series.gramsMaximum).rounded())) g")
                        }
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if options.glucose, let anchor = proxy.plotFrame {
                    cgmLine(proxy, plot: geometry[anchor], top: top)
                }
            }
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
        switch model.period.range {
        case .day:
            AxisMarks(values: .stride(by: .hour, count: 6)) {
                AxisGridLine()
                AxisValueLabel(format: style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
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
