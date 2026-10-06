import Foundation

/// An explicit recurring meal assumption; it never creates a recorded event.
public struct UsualMeal: Sendable, Equatable {
    public let hour: Int
    public let minute: Int
    public let carbsG: Double

    public init?(hour: Int, minute: Int, carbsG: Double) {
        guard (0...23).contains(hour), (0...59).contains(minute),
            carbsG.isFinite, carbsG > 0 else { return nil }
        self.hour = hour
        self.minute = minute
        self.carbsG = carbsG
    }

    /// Today's usual meal can explain an earlier food bolus only after its
    /// window has passed, without displacing recorded food or the current meal.
    public func assumption(
        before instant: Date, recordedFoodInstants: [Date], calendar: Calendar
    ) -> UsualMealOccurrence? {
        guard let mealInstant = calendar.date(
            bySettingHour: hour, minute: minute, second: 0, of: instant),
            instant.timeIntervalSince(mealInstant) > FoodOffsetWindow.window,
            !recordedFoodInstants.contains(where: {
                abs($0.timeIntervalSince(mealInstant)) <= FoodOffsetWindow.window
            }) else { return nil }
        return UsualMealOccurrence(instant: mealInstant, carbsG: carbsG)
    }
}

public struct UsualMealOccurrence: Sendable, Equatable {
    public let instant: Date
    public let carbsG: Double

    public func explains(_ bolus: DatedBolus, before subjectInstant: Date) -> Bool {
        // A bolus still inside the current meal's pre-bolus window belongs to
        // that meal's calculation, even if the usual breakfast time is nearby.
        subjectInstant.timeIntervalSince(bolus.instant) > FoodOffsetWindow.window
            && abs(bolus.instant.timeIntervalSince(instant)) <= FoodOffsetWindow.window
    }
}
