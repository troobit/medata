import Estimation
import Platform
import Records
import SwiftUI
import Tokens
import Training

/// The Estimation log (training 12.5, 12.7): every attempt kept while developer mode was on, newest
/// first. It offers no editing and no deletion.
struct EstimationLogPage: View {
    @Environment(TrainingServices.self) private var training
    /// Nothing until they are first read.
    @State private var entries: [EstimationLogRow]?

    var body: some View {
        List(entries ?? []) { entry in
            NavigationLink { EstimationLogEntryPage(attempt: entry.id) } label: { label(entry) }
                .accessibilityIdentifier("EstimationLogRow")
        }
        .overlay {
            if entries?.isEmpty == true { ContentUnavailableView { Text("No estimates") } }
        }
        .accessibilityIdentifier("EstimationLogPage")
        .noteScreen("Settings/EstimationLog")
        .navigationTitle("Estimation log")
        .task {
            do {
                for try await rows in training.entries.observe() { entries = rows }
            } catch {
                Log(category: "training").error("log_list.failed")
            }
        }
    }

    private func label(_ entry: EstimationLogRow) -> some View {
        LabeledContent {
            if let carbohydrate = entry.carbohydrate { Text(MealText.grams(carbohydrate)) }
        } label: {
            Text(entry.result.rawValue.capitalized)
            Text(EventText.dateTime(entry.time))
        }
    }
}

/// One entry: a row for every value it holds (12.6), indented under what holds it, and one row for
/// each shape model.
struct EstimationLogEntryPage: View {
    let attempt: UUID

    @Environment(TrainingServices.self) private var training
    @State private var rows: [EntryRow] = []
    @State private var failed = false

    var body: some View {
        List(rows) { row in
            Group {
                if let value = row.value {
                    LabeledContent(row.label, value: value)
                } else {
                    Text(row.label).font(.row)
                }
            }
            .padding(.leading, CGFloat(row.depth) * Spacing.m)
            .accessibilityIdentifier("EntryRow.\(row.path.joined(separator: "."))")
        }
        .overlay {
            if failed { ContentUnavailableView { Text("Couldn't read this entry") } }
        }
        .accessibilityIdentifier("EstimationLogEntryPage")
        .noteScreen("Settings/EstimationLog")
        .navigationTitle("Entry")
        .onAppear {
            do {
                rows = try training.entries.entry(attempt)?.shownRows ?? []
            } catch {
                failed = true
                Log(category: "training").error("log_entry.unreadable", .id(attempt))
            }
        }
    }
}

private extension EstimationLogEntry {
    /// The entry's rows, with a shape model's three values in one.
    var shownRows: [EntryRow] {
        rows().compactMap { row in
            guard row.path[0] == "shapeModels", row.depth > 0, let run = Int(row.path[1]).flatMap({ shapeModels?[$0] }) else { return row }
            return row.depth == 1 ? EntryRow(path: row.path, label: run.role.words, value: "\(run.result.words), \(run.milliseconds) ms") : nil
        }
    }
}

private extension ModelRole {
    var words: String {
        switch self {
        case .segmenter: "Segmenter"
        case .reconstruction: "Reconstruction"
        case .depthCompletion: "Depth completion"
        }
    }
}

private extension ModelRun.Result {
    var words: String {
        switch self {
        case .answered: "Answered"
        case .failed: "Failed"
        case .timeout: "Ran out of time"
        case .busy: "Not started"
        }
    }
}
