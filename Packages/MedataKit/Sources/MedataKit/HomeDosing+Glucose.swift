import Dosing
import Glucose
import Observation

extension HomeDosing {
    /// Sets `lowerBound` from glucose's target range now and at every change of it (dosing
    /// design, Data that crosses module boundaries). The app calls this once at launch.
    public func follow(_ glucose: GlucoseService) {
        lowerBound = glucose.settings.target.lower
        withObservationTracking {
            _ = glucose.settings.target.lower
        } onChange: { [weak self, weak glucose] in
            // `onChange` runs before the change is made, so the new bound is read in the next step.
            Task { @MainActor in
                guard let self, let glucose else { return }
                self.follow(glucose)
            }
        }
    }
}
