import Estimation
import Navigation
import SwiftUI
import Tokens
import Training

/// `Weighed mass` (training section 13), in a sheet from the menu of the review and of meal detail
/// while developer mode is on: the foods that were on the plate, each with a field for its grams.
struct WeighedMassSheet: View {
    static let sheetName = "weighedMass"

    let foods: FoodIndex
    /// The review keeps the record until `Record`; meal detail stores it.
    let save: (WeighedRecord) throws -> Void

    @Environment(AppRouter.self) private var router
    @State private var model: WeighedMassModel
    @State private var showsAdd = false

    init(meal: UUID, editor: MealEditor, saved: WeighedRecord?, services: MealServices, save: @escaping (WeighedRecord) throws -> Void) {
        foods = services.foodIndex
        self.save = save
        _model = State(initialValue: WeighedMassModel(meal: meal, editor: editor, saved: saved, database: services.foods))
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach($model.foods) { $food in
                    NumberField(food.name, entry: $food.grams, unit: "g")
                        .accessibilityIdentifier("WeighedFood.\(food.food)")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Remove", role: .destructive) { model.remove(food) }
                        }
                }
                Button("Add a food", systemImage: "plus") { showsAdd = true }
                    .accessibilityIdentifier("WeighedAddFood")
            }
            .accessibilityIdentifier("WeighedMassSheet")
            .noteScreen("WeighedMass")
            .navigationTitle("Weighed mass")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                        .accessibilityIdentifier("WeighedMassClose")
                }
            }
            .safeAreaInset(edge: .bottom) {
                SaveButton("Save weighed mass") { try save(model.record(at: Date())) }
                    .disabled(!model.canSave)
                    .accessibilityIdentifier("WeighedMassSave")
                    .padding(Spacing.m)
            }
            // Drinks as well: whatever was on the scale (13.2).
            .pageSheet(AddFoodSheet.sheetName, isPresented: $showsAdd) {
                AddFoodSheet(foods: foods, kind: nil, add: model.add)
            }
        }
        .onChange(of: model.holdsWork, initial: true) {
            router.setHoldsWork(model.holdsWork, for: .pageSheet(Self.sheetName))
        }
    }
}
