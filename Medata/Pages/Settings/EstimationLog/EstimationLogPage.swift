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

/// One entry: a row for every value it holds (12.6), indented under what holds it.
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
                rows = try training.entries.entry(attempt)?.rows() ?? []
            } catch {
                failed = true
                Log(category: "training").error("log_entry.unreadable", .id(attempt))
            }
        }
    }
}
