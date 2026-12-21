import Glucose

/// The one line shown for each reason a source is not working (glucose 3.2), and for each reason
/// a sensor cannot be read (6.7). Glucose settings and its sheets take their failure copy from here.
extension SourceFailure {
    var line: String {
        switch self {
        case .unrecognised: "Data not recognised"
        case .signInRejected: "Sign-in rejected"
        case .accountStepPending: "Finish account setup in LibreLinkUp"
        case .followsNoOne: "Account follows no one"
        case .followsSeveral: "Account follows more than one person"
        case .tooFrequent: "Too many requests"
        case .updateRequired: "Client version refused"
        case .unreachable: "Cannot reach LibreLinkUp"
        case .credentialsUnavailable: "Stored sign-in unavailable"
        case .healthUnavailable: "Apple Health unavailable"
        }
    }
}

extension SensorReadFailure {
    var line: String {
        switch self {
        case .unrecognised: "Data not recognised"
        case .refused: "Sensor refused"
        }
    }
}
