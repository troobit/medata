import Estimation
import SwiftUI
import Tokens

/// A list of foods with search (estimation 10.3, 10.12). The change-food sheet and `Add a food`
/// show it, and so can any page that asks for a food from the database.
struct FoodSearch<Header: View>: View {
    let foods: FoodIndex
    /// The kind of food offered, or both.
    let kind: FoodKind?
    /// The heading of the foods, where the list has other sections.
    var title: String?
    @Binding var search: String
    let choose: (Food) -> Void
    @ViewBuilder var header: () -> Header

    var body: some View {
        List {
            header()
            Section(title ?? "") {
                ForEach(foods.foods(kind, matching: search)) { food in
                    Button(food.name) { choose(food) }
                        .accessibilityIdentifier("Food.\(food.id)")
                }
            }
        }
        .foregroundStyle(Color.textPrimary)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
    }
}

/// The change-food sheet (estimation 10.3 to 10.7, 10.10): the shortlist, then `Not in the database`,
/// `Keep <estimated name>` for a food that was changed and `Remove`, which could not be reached below
/// some 2,000 foods, then `All foods` with search. While something is typed only `Not in the database`
/// stands above the foods found, which the keyboard would otherwise cover. Choosing anything closes it.
struct ChangeFoodSheet: View {
    static let sheetName = "changeFood"

    let row: MealState.Row
    let shortlist: Shortlist
    let foods: FoodIndex
    /// Whether the row was changed and has an estimate to return to (10.2, 12.8).
    let offersKeep: Bool
    let choose: (FoodChoice, ChoiceSource) -> Void
    let remove: () -> Void
    let keep: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            FoodSearch(foods: foods, kind: row.foodKind, title: "All foods", search: $search) { food in
                close { choose(.listed(food.id), .allFoods) }
            } header: {
                if typed.isEmpty, let heading = shortlist.heading {
                    Section(heading == .recent ? "Recent" : "Suggested") {
                        ForEach(Array(shortlist.foods.enumerated()), id: \.element.id) { position, food in
                            Button(food.name) {
                                close { choose(.listed(food.id), .shortlist(position: position + 1, heading: heading)) }
                            }
                            .accessibilityIdentifier("Shortlist.\(position + 1)")
                        }
                    }
                }
                Section {
                    // Names the food with the text typed in the search field (10.7).
                    Button("Not in the database") { close { choose(.named(typed), .allFoods) } }
                        .disabled(typed.isEmpty)
                        .accessibilityIdentifier("NotInDatabase")
                    if typed.isEmpty {
                        if offersKeep, let estimated = row.estimated {
                            Button("Keep \(estimated.name)") { close(keep) }
                                .accessibilityIdentifier("KeepEstimate")
                        }
                        Button("Remove", role: .destructive) { close(remove) }
                            .accessibilityIdentifier("RemoveFood")
                    }
                }
            }
            .accessibilityIdentifier("ChangeFoodSheet")
            .noteScreen("ChangeFood")
            .navigationTitle(row.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("ChangeFoodClose")
                }
            }
        }
    }

    private var typed: String {
        search.trimmingCharacters(in: .whitespaces)
    }

    private func close(_ action: () -> Void) {
        action()
        dismiss()
    }
}

/// `Add a food` (estimation 10.12): the solid foods of the database, with search, or those of
/// another kind or of both where the page asks for them.
struct AddFoodSheet: View {
    static let sheetName = "addFood"

    let foods: FoodIndex
    /// The kind of food offered, or both.
    var kind: FoodKind? = .solid
    let add: (Food) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            FoodSearch(foods: foods, kind: kind, search: $search) { food in
                add(food)
                dismiss()
            } header: {
                EmptyView()
            }
            .accessibilityIdentifier("AddFoodSheet")
            .noteScreen("ChangeFood")
            .navigationTitle("Add a food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("AddFoodClose")
                }
            }
        }
    }
}
