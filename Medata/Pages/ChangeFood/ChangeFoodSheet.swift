import Estimation
import SwiftUI
import Tokens

/// A list of foods with search (estimation 10.3, 10.12). The change-food sheet and `Add a food`
/// show it, and so can any page that asks for a food from the list.
struct FoodSearch<Header: View, Footer: View>: View {
    let foods: [Food]
    /// The heading of the foods, where the list has other sections.
    var title: String?
    @Binding var search: String
    let choose: (Food) -> Void
    @ViewBuilder var header: () -> Header
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        List {
            header()
            Section(title ?? "") {
                ForEach(found) { food in
                    Button(food.name) { choose(food) }
                        .accessibilityIdentifier("Food.\(food.id)")
                }
            }
            footer()
        }
        .foregroundStyle(Color.textPrimary)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
    }

    private var found: [Food] {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        return wanted.isEmpty ? foods : foods.filter { $0.name.localizedStandardContains(wanted) }
    }
}

/// The change-food sheet (estimation 10.3 to 10.7, 10.10): the shortlist, `All foods` with search,
/// `Not in the database`, `Remove`, and `Keep <estimated name>` for a food that was changed.
/// Choosing anything closes it.
struct ChangeFoodSheet: View {
    static let sheetName = "changeFood"

    let row: MealState.Row
    let shortlist: Shortlist
    let allFoods: [Food]
    /// Whether the row was changed and has an estimate to return to (10.2, 12.8).
    let offersKeep: Bool
    let choose: (FoodChoice, ChoiceSource) -> Void
    let remove: () -> Void
    let keep: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            FoodSearch(foods: allFoods, title: "All foods", search: $search) { food in
                close { choose(.listed(food.id), .allFoods) }
            } header: {
                if let heading = shortlist.heading {
                    Section(heading == .recent ? "Recent" : "Suggested") {
                        ForEach(Array(shortlist.foods.enumerated()), id: \.element.id) { position, food in
                            Button(food.name) {
                                close { choose(.listed(food.id), .shortlist(position: position + 1, heading: heading)) }
                            }
                            .accessibilityIdentifier("Shortlist.\(position + 1)")
                        }
                    }
                }
            } footer: {
                Section {
                    // Names the food with the text typed in the search field (10.7).
                    Button("Not in the database") { close { choose(.named(typed), .allFoods) } }
                        .disabled(typed.isEmpty)
                        .accessibilityIdentifier("NotInDatabase")
                    if offersKeep, let estimated = row.estimated {
                        Button("Keep \(estimated.name)") { close(keep) }
                            .accessibilityIdentifier("KeepEstimate")
                    }
                    Button("Remove", role: .destructive) { close(remove) }
                        .accessibilityIdentifier("RemoveFood")
                }
            }
            .accessibilityIdentifier("ChangeFoodSheet")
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

/// `Add a food` (estimation 10.12): the solid foods of the food list, with search.
struct AddFoodSheet: View {
    static let sheetName = "addFood"

    let foods: [Food]
    let add: (Food) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            FoodSearch(foods: foods, search: $search) { food in
                add(food)
                dismiss()
            } header: {
                EmptyView()
            } footer: {
                EmptyView()
            }
            .accessibilityIdentifier("AddFoodSheet")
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
