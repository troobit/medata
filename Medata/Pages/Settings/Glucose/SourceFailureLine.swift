import Glucose

// The copy Glucose settings shows for a source's state (glucose 3.2, 6.6): every line is in this
// file.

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

extension SensorReadFailure {
    /// The reason shown with `Cannot read sensor` (6.7).
    var line: String {
        switch self {
        case .unrecognised: "Data not recognised"
        case .refused: "Refused by the sensor"
        }
    }
}

extension SourceState {
    /// The state's line, and the reason with it where there is one.
    var line: (state: String, reason: String?) {
        switch self {
        case .notConnected: ("Not connected", nil)
        case .notSelected: ("Not selected", nil)
        case .working: ("Working", nil)
        case .noReadingsReceived: ("No readings received", nil)
        case .notWorking(let failure): ("Not working", failure.line)
        case .sensor(let state): state.line
        }
    }
}

extension SensorState {
    /// The states of the table of glucose 6.6.
    var line: (state: String, reason: String?) {
        switch self {
        case .notPaired: ("Not paired", nil)
        case .notSelected: ("Not selected", nil)
        case .bluetoothOff: ("Bluetooth off", nil)
        case .bluetoothDenied: ("Bluetooth access denied", nil)
        case .searching: ("Searching", nil)
        case .connected: ("Connected", nil)
        case .noSignal: ("No signal", nil)
        case .cannotRead(let failure): ("Cannot read sensor", failure.line)
        case .ended: ("Sensor ended", nil)
        }
    }
}
