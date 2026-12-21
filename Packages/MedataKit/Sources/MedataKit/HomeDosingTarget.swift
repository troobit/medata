import Dosing
import Glucose
import Observation

extension HomeDosing {
    /// What the app's Home shows for dosing: a low is a run of readings below glucose's target range,
    /// as the range stands now and after each change to it (dosing section 15).
    public convenience init(schedules: ScheduledDoseStore, glucose: GlucoseService) {
        self.init(schedules: schedules, lowerBound: glucose.settings.target.lower)
        let bounds = Observations { glucose.settings.target.lower }
        Task { [weak self] in
            for await bound in bounds {
                guard let self else { return }
                lowerBound = bound
            }
        }
    }
}
