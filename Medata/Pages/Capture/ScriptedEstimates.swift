#if DEBUG
import Estimation
import Foundation

/// Outcomes a UI test gives the capture page in place of the estimator's, so each refusal and
/// failure can be shown on the stub build (estimation tasks, 17.1).
///
/// `MEDATA_ESTIMATE` is a comma-separated list: `wait=<seconds>` holds every estimate that long
/// before it finishes; a `RefusalReason` (`noFood`), `error` or `error=<kind>` is the outcome of
/// one estimate, in order. Once the outcomes are used up the estimator runs.
final class ScriptedEstimates {
    private let wait: Double
    private var outcomes: [EstimateOutcome]

    init(_ text: String) {
        var wait = 0.0
        var outcomes: [EstimateOutcome] = []
        for item in text.split(separator: ",") {
            let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
            let value = parts.count == 2 ? parts[1] : nil
            switch parts[0] {
            case "wait": wait = value.flatMap(Double.init) ?? 0
            case "error": outcomes.append(.failed(kind: value))
            default:
                if let reason = RefusalReason(rawValue: parts[0]) { outcomes.append(.refused(reason, partial: nil)) }
            }
        }
        self.wait = wait
        self.outcomes = outcomes
    }

    static func fromEnvironment() -> ScriptedEstimates? {
        ProcessInfo.processInfo.environment["MEDATA_ESTIMATE"].map(ScriptedEstimates.init)
    }

    /// The next outcome after the wait, or nil where the estimator is to run. An estimate abandoned
    /// during the wait uses none.
    func next() async -> EstimateOutcome? {
        try? await Task.sleep(for: .seconds(wait))
        guard !Task.isCancelled, !outcomes.isEmpty else { return nil }
        return outcomes.removeFirst()
    }
}
#endif
