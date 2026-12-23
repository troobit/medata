import Estimation
import Platform
import Records
import SwiftUI
import Tokens
import Training

/// Benchmark (training section 14): how far each method's estimates were from what was weighed, for
/// each capture path, and the meals the figures rest on.
struct BenchmarkPage: View {
    @Environment(TrainingServices.self) private var training
    /// Nothing until it is first worked out.
    @State private var report: BenchmarkReport?
    @State private var failed = false

    var body: some View {
        List {
            if let report {
                figures(report)
                weighedRecords(report)
                scoredMeals(report)
            }
        }
        .overlay {
            if failed {
                ContentUnavailableView { Text("Couldn't read the weighed meals") }
            } else if report?.complete == 0 {
                ContentUnavailableView { Text("No weighed meals") }
            }
        }
        .accessibilityIdentifier("BenchmarkPage")
        .noteScreen("Settings/Benchmark")
        .navigationTitle("Benchmark")
        .task {
            do {
                for try await latest in training.benchmark.observe() { (report, failed) = (latest, false) }
            } catch {
                (report, failed) = (nil, true)
                Log(category: "training").error("benchmark.failed")
            }
        }
    }

    /// A section for each capture path with a row for each method, then one for each path with a row for each tier (14.2, 14.10).
    @ViewBuilder
    private func figures(_ report: BenchmarkReport) -> some View {
        if report.complete > 0 {
            ForEach(CapturePath.allCases, id: \.self) { path in
                let methods = report.figures.filter { $0.key.path == path }
                if !methods.isEmpty {
                    Section(CaptureCopy.path(path)) {
                        ForEach(methods, id: \.key) { figures in
                            FiguresRow(title: figures.key.method, note: BenchmarkText.chosen(figures), lines: BenchmarkText.lines(figures))
                                .accessibilityIdentifier("BenchmarkMethod.\(path.rawValue).\(figures.key.method)")
                        }
                    }
                }
            }
            ForEach(CapturePath.allCases, id: \.self) { path in
                let tiers = report.tiers.filter { $0.path == path }
                if !tiers.isEmpty {
                    Section("\(CaptureCopy.path(path)) by confidence") {
                        ForEach(tiers, id: \.tier) { figures in
                            FiguresRow(title: figures.tier.rawValue, note: nil, lines: BenchmarkText.lines(figures))
                                .accessibilityIdentifier("BenchmarkTier.\(path.rawValue).\(figures.tier.rawValue)")
                        }
                    }
                }
            }
        }
    }

    /// What the figures say of their meals (1.6), and the weighed records they leave out (7.6, 14.9).
    private func weighedRecords(_ report: BenchmarkReport) -> some View {
        Section {
            if report.complete > 0 {
                Text(BenchmarkText.selection)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("BenchmarkSelection")
                LabeledContent("Kept for calibration, not scored", value: "\(report.fit)")
                    .accessibilityIdentifier("BenchmarkFit")
            }
            LabeledContent("Partly weighed, not scored", value: "\(report.partial)")
                .accessibilityIdentifier("BenchmarkPartial")
        }
    }

    @ViewBuilder
    private func scoredMeals(_ report: BenchmarkReport) -> some View {
        if !report.meals.isEmpty {
            Section("Scored meals") {
                ForEach(report.meals, id: \.attempt) { meal in
                    NavigationLink { MealDetailPage(meal: meal.attempt) } label: {
                        LabeledContent {
                            Text(BenchmarkText.difference(meal.difference))
                        } label: {
                            Text(BenchmarkText.amounts(meal))
                            Text(EventText.dateTime(meal.time))
                        }
                    }
                    .accessibilityIdentifier("BenchmarkMeal")
                }
            }
        }
    }
}

/// A method's or a tier's name over its figures, read as one element.
private struct FiguresRow: View {
    let title: String
    let note: String?
    let lines: [BenchmarkText.Line]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.row)
                Spacer()
                if let note {
                    Text(note)
                        .font(.tag)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            ForEach(lines, id: \.label) { line in
                LabeledContent(line.label, value: line.value)
                    .font(.secondaryValue.monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
    }
}
