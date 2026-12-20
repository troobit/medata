import Glucose

// The one line shown for each state of a source (glucose 3.2, 5.8) and of the sensor (6.6). A
// source that is not working, or a sensor that cannot be read, shows its reason beneath, from
// `SourceFailureCopy`. Bluetooth access denied and Apple Health's `No readings received` are
// shown through `PermissionNotice`, with these same lines.

extension SourceState {
    var line: String {
        switch self {
        case .notConnected: "Not connected"
        case .notSelected: "Not selected"
        case .working: "Working"
        case .noReadingsReceived: "No readings received"
        case .notWorking: "Not working"
        case .sensor(let state): state.line
        }
    }
}

extension SensorState {
    var line: String {
        switch self {
        case .notPaired: "Not paired"
        case .notSelected: "Not selected"
        case .bluetoothOff: "Bluetooth off"
        case .bluetoothDenied: "Bluetooth access denied"
        case .searching: "Searching"
        case .connected: "Connected"
        case .noSignal: "No signal"
        case .cannotRead: "Cannot read sensor"
        case .ended: "Sensor ended"
        }
    }
}
