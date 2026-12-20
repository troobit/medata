import Glucose

extension SourceFailure {
    /// The line Glucose settings shows with a source that is not working (glucose 3.2): the
    /// shortest that names the failure. Every line is in this one table.
    var line: String {
        switch self {
        case .unrecognised: "Data not recognised"
        case .signInRejected: "Sign-in rejected"
        case .accountStepPending: "Finish setup in the LibreLinkUp app"
        case .followsNoOne: "Account follows no one"
        case .followsSeveral: "Account follows more than one person"
        case .tooFrequent: "Too many requests"
        case .updateRequired: "App version refused"
        case .unreachable: "Server unreachable"
        case .credentialsUnavailable: "Saved sign-in unreadable"
        case .healthUnavailable: "Apple Health unavailable"
        }
    }
}
