import Estimation
import SwiftUI
import Tokens

/// `All foods`: the food list's foods by name, narrowed by the search field (estimation 10.3, 10.12).
/// The change-food sheet and `Add a food` show it, and training's weighed-mass page presents it.
/// `leading` shows above the foods while the search field is empty; `trailing` is given the typed
/// text and shows below them. Place it in a `NavigationStack`.
struct FoodSearch<Leading: View, Trailing: View>: View {
    let foods: [Food]
    let choose: (Food) -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: (String) -> Trailing

    @State private var query = ""

    var body: some View {
        List {
            if query.isEmpty {
                leading()
            }
            Section("All foods") {
                ForEach(matches) { food in
                    Button(food.name) { choose(food) }
                        .foregroundStyle(Color.textPrimary)
                        .accessibilityIdentifier("AllFoods.\(food.id)")
                }
            }
            trailing(query)
        }
        .searchable(text: $query)
    }

    private var matches: [Food] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return foods
            .filter { text.isEmpty || $0.name.localizedStandardContains(text) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension FoodSearch where Leading == EmptyView, Trailing == EmptyView {
    /// The foods and the search field alone.
    init(foods: [Food], choose: @escaping (Food) -> Void) {
        self.init(foods: foods, choose: choose, leading: { EmptyView() }, trailing: { _ in EmptyView() })
    }
}
