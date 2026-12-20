import Foundation
import Records
import Testing
@testable import Glucose

/// `SensorState.derive`: the sensor states of glucose 6.6 in the design's order, the first
/// matching row applying (5.8, 6.6).
struct SensorStateTests {
    /// One row of the design's order table: the condition it tests and the state it gives.
    enum Row: Int, CaseIterable, Sendable, CustomTestStringConvertible {
        case searching = 1, notPaired, notSelected, bluetoothDenied, bluetoothOff, ended, cannotRead, readRecently
        case notConnectedSinceLaunch, otherwise

        var testDescription: String { "row \(rawValue), \(self)" }

        /// Makes the row's condition true.
        func apply(to inputs: inout Inputs) {
            switch self {
            case .searching: inputs.conditions.searching = true
            case .notPaired: inputs.conditions.paired = false
            case .notSelected: inputs.cgmConnection = .libreLinkUp
            case .bluetoothDenied: inputs.conditions.bluetooth = .unauthorised
            case .bluetoothOff: inputs.conditions.bluetooth = .poweredOff
            case .ended: inputs.conditions.ended = true
            case .cannotRead: inputs.conditions.failure = .refused
            case .readRecently: inputs.conditions.lastReadingAt = now.addingTimeInterval(-60)
            case .notConnectedSinceLaunch: inputs.conditions.connectedSinceLaunch = false
            case .otherwise: break
            }
        }

        var state: SensorState {
            switch self {
            case .searching: .searching
            case .notPaired: .notPaired
            case .notSelected: .notSelected
            case .bluetoothDenied: .bluetoothDenied
            case .bluetoothOff: .bluetoothOff
            case .ended: .ended
            case .cannotRead: .cannotRead(.refused)
            case .readRecently: .connected
            case .notConnectedSinceLaunch: .searching
            case .otherwise: .noSignal
            }
        }
    }

    struct Inputs {
        /// Paired, Bluetooth on, connected since launch and nothing read: only row 10 holds.
        var conditions = SensorConditions(paired: true, bluetooth: .poweredOn, connectedSinceLaunch: true)
        var cgmConnection = CgmConnection.sensor

        var state: SensorState {
            SensorState.derive(conditions, cgmConnection: cgmConnection, at: now)
        }
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test(arguments: Row.allCases)
    func eachRowGivesItsState(_ row: Row) {
        var inputs = Inputs()
        row.apply(to: &inputs)
        #expect(inputs.state == row.state)
    }

    /// Bluetooth authorisation and power are one reported value, so rows 4 and 5 never hold
    /// together and that pair is left out.
    static let adjacentPairs = zip(Row.allCases, Row.allCases.dropFirst()).filter { $0 != (.bluetoothDenied, .bluetoothOff) }

    @Test(arguments: adjacentPairs)
    func ofTwoAdjacentRowsTheFirstApplies(_ first: Row, _ second: Row) {
        var inputs = Inputs()
        first.apply(to: &inputs)
        second.apply(to: &inputs)
        #expect(inputs.state == first.state)
    }

    @Test func aReadingReadExactlyThreeMinutesAgoIsConnected() {
        var inputs = Inputs()
        inputs.conditions.lastReadingAt = Date(milliseconds: Self.now.milliseconds - 180_000)
        #expect(inputs.state == .connected)
    }

    @Test func aReadingReadOneMillisecondMoreThanThreeMinutesAgoIsNoSignal() {
        var inputs = Inputs()
        inputs.conditions.lastReadingAt = Date(milliseconds: Self.now.milliseconds - 180_001)
        #expect(inputs.state == .noSignal)
    }

    @Test func bluetoothNotYetReportedLeavesTheLaterRowsToDecide() {
        var inputs = Inputs()
        inputs.conditions.bluetooth = nil
        #expect(inputs.state == .noSignal)
        inputs.conditions.lastReadingAt = Self.now
        #expect(inputs.state == .connected)
    }
}

private let now = SensorStateTests.now
