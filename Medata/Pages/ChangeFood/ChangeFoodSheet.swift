import Estimation
import SwiftUI

/// The change-food sheet (estimation 10.2 to 10.7, 10.10 to 10.12; copy from
/// `visual/pages/meal-review.md`). For a row: its shortlist under `Recent` or `Suggested`, `All foods`
/// with search, `Not in the database`, then `Remove` or `Restore`, and `Keep <estimated name>` once
/// the row has changed. For `Add a food`: the solid foods with search. Every choice is one change and
/// closes the sheet. The review and meal detail present it with `.pageSheet` in a `NavigationStack`.
struct ChangeFoodSheet: View {
    static let sheetName = "ChangeFood"

    enum Purpose: Equatable {
        /// The row with this number.
        case change(Int)
        case add
    }

    let purpose: Purpose
    let state: MealState
    let meals: MealServices
    let change: (Change) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var shortlist: Shortlist?

    var body: some View {
        Group {
            switch purpose {
            case .change(let number):
                if let row = state.rows.first(where: { $0.number == number }) {
                    changeFood(row)
                }
            case .add:
                FoodSearch(foods: foods(of: [.solid])) { finish(state.addition(of: $0)) }
            }
        }
        .accessibilityIdentifier("ChangeFoodSheet")
        .navigationTitle(purpose == .add ? "Add a food" : "Change food")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("ChangeFoodClose")
            }
        }
    }

    private func changeFood(_ row: MealRow) -> some View {
        FoodSearch(foods: foods(of: Shortlist.kinds(of: row, in: state))) { food in
            finish(.food(row: row.number, to: .listed(food.id), from: .allFoods))
        } leading: {
            if let shortlist, let heading = shortlist.heading {
                Section {
                    ForEach(Array(shortlist.foods.enumerated()), id: \.element.id) { index, food in
                        Button(food.name) {
                            finish(.food(row: row.number, to: .listed(food.id), from: .shortlist(position: index + 1, heading: heading)))
                        }
                        .accessibilityIdentifier("Shortlist.\(index + 1)")
                    }
                } header: {
                    Text(heading == .recent ? "Recent" : "Suggested")
                        .accessibilityIdentifier("ShortlistHeading")
                }
            }
        } trailing: { query in
            let name = query.trimmingCharacters(in: .whitespaces)
            Section {
                Button("Not in the database") { finish(.food(row: row.number, to: .named(name), from: .allFoods)) }
                    .disabled(name.isEmpty)
                    .accessibilityIdentifier("NotInDatabase")
            }
            if query.isEmpty {
                Section {
                    if row.removed {
                        Button("Restore") { finish(.restore(row: row.number)) }
                            .accessibilityIdentifier("RestoreFood")
                    } else {
                        Button("Remove", role: .destructive) { finish(.remove(row: row.number)) }
                            .accessibilityIdentifier("RemoveFood")
                    }
                    if let estimated = row.estimated, estimated != row.current {
                        Button("Keep \(estimated.name)") { finish(.keepEstimate(row: row.number)) }
                            .accessibilityIdentifier("KeepEstimate")
                    }
                }
            }
        }
        .task { await loadShortlist(row) }
    }

    /// The food list's foods of these kinds.
    private func foods(of kinds: Set<FoodKind>) -> [Food] {
        meals.foodDatabase.foods.filter { kinds.contains($0.kind) }
    }

    /// The recent choices are read once the sheet shows; a failed read leaves the suggestions alone.
    private func loadShortlist(_ row: MealRow) async {
        var recent: [String] = []
        if let estimated = state.estimate.foods.first(where: { $0.number == row.number }) {
            recent = (try? await meals.store.recentChoices(for: estimated)) ?? []
        }
        shortlist = Shortlist.make(for: row, in: state, recent: recent)
    }

    private func finish(_ choice: Change) {
        change(choice)
        dismiss()
    }
}
