import Testing
@testable import Records

/// The save labels of the entry sheet (3.3, 3.4, 5.3; records design, Entry sheet).
struct EventTextTests {
    @Test func carbohydrateLabels() {
        #expect(EventText.saveLabel(carbs: 62, alcohol: nil) == "Save 62 g")
        #expect(EventText.saveLabel(carbs: 17, alcohol: 2.2) == "Save 17 g · 2.2 std")
        #expect(EventText.saveLabel(carbs: 0, alcohol: 3) == "Save 0 g · 3.0 std")
        #expect(EventText.saveLabel(carbs: nil, alcohol: 2.2) == "Save")
        #expect(EventText.saveAndAddPresetLabel(carbs: 62, alcohol: nil) == "Save 62 g and add preset")
        #expect(EventText.saveAndAddPresetLabel(carbs: 17, alcohol: 2.2) == "Save 17 g · 2.2 std and add preset")
    }

    @Test func insulinGlucoseAndActivityLabels() {
        #expect(EventText.saveLabel(units: 12, kind: "bolus") == "Save 12 U bolus")
        #expect(EventText.saveLabel(units: nil, kind: "basal") == "Save")
        #expect(EventText.saveLabel(glucose: 6.2) == "Save 6.2 mmol/L")
        #expect(EventText.saveLabel(glucose: 12) == "Save 12.0 mmol/L")
        #expect(EventText.saveLabel(activity: .walk, minutes: nil) == "Save Walk")
        #expect(EventText.saveLabel(activity: .walk, minutes: 45) == "Save Walk 45 min")
        #expect(EventText.saveLabel(activity: .waterPolo, minutes: 60) == "Save Water polo 60 min")
    }

    @Test func everyActivityKindHasAName() {
        #expect(ActivityKind.allCases.map(EventText.name) == ["Swim", "Water polo", "Cycle", "Run", "Walk", "Gym", "Other"])
        #expect(EventText.insulinKind("bolus") == "Bolus" && EventText.insulinKind("basal") == "Basal")
    }
}
