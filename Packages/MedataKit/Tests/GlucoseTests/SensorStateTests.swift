import Foundation
import Testing
@testable import Glucose

/// The sensor's state: the first matching row of the design's order table (glucose 5.8, 6.6).
struct SensorStateTests {
    private typealias Inputs = SensorState.Inputs

    /// A paired, selected sensor with nothing else true: only the last two rows can match.
    private let paired = Inputs(paired: true, cgmConnection: .sensor)

    private func state(_ change: (inout Inputs) -> Void) -> SensorState {
        var inputs = paired
        change(&inputs)
        return SensorState.derive(inputs, at: base)
    }

    // MARK: One row each

    @Test func aRunningSearchIsSearching() {
        #expect(state { $0.searching = true } == .searching)
    }

    @Test func noStoredIdentifierIsNotPaired() {
        #expect(state { $0.paired = false } == .notPaired)
    }

    @Test func libreLinkUpAsTheConnectionIsNotSelected() {
        #expect(state { $0.cgmConnection = .libreLinkUp } == .notSelected)
    }

    @Test func deniedBluetoothAccessIsBluetoothDenied() {
        #expect(state { $0.bluetoothAccess = .denied } == .bluetoothDenied)
    }

    @Test func bluetoothPoweredOffIsBluetoothOff() {
        #expect(state { $0.bluetoothOff = true } == .bluetoothOff)
    }

    @Test func anEndedSensorIsEnded() {
        #expect(state { $0.ended = true } == .ended)
    }

    @Test func aSessionFailureIsCannotReadWithTheFailure() {
        #expect(state { $0.sessionFailure = .refused } == .cannotRead(.refused))
        #expect(state { $0.sessionFailure = .unrecognised } == .cannotRead(.unrecognised))
    }

    @Test func aReadingInTheLastThreeMinutesIsConnected() {
        #expect(state { $0.lastReadingAt = base - 60 } == .connected)
    }

    @Test func notConnectedSinceLaunchIsSearching() {
        #expect(state { $0.connectedSinceLaunch = false } == .searching)
    }

    @Test func otherwiseNoSignal() {
        #expect(state { $0.connectedSinceLaunch = true } == .noSignal)
        #expect(state { $0.connectedSinceLaunch = true; $0.lastReadingAt = base - 600 } == .noSignal)
    }

    // MARK: The three-minute boundary

    @Test func aReadingExactlyThreeMinutesOldIsConnected() {
        #expect(state { $0.connectedSinceLaunch = true; $0.lastReadingAt = base - 180 } == .connected)
    }

    @Test func aReadingOneMillisecondOlderIsNoSignal() {
        #expect(state { $0.connectedSinceLaunch = true; $0.lastReadingAt = base - 180.001 } == .noSignal)
    }

    // MARK: Adjacent rows, both true: the earlier row applies

    @Test func aSearchComesBeforeNotPaired() {
        #expect(state { $0.searching = true; $0.paired = false } == .searching)
    }

    @Test func notPairedComesBeforeNotSelected() {
        #expect(state { $0.paired = false; $0.cgmConnection = .libreLinkUp } == .notPaired)
    }

    @Test func notSelectedComesBeforeBluetoothDenied() {
        #expect(state { $0.cgmConnection = .libreLinkUp; $0.bluetoothAccess = .denied } == .notSelected)
    }

    @Test func bluetoothDeniedComesBeforeBluetoothOff() {
        #expect(state { $0.bluetoothAccess = .denied; $0.bluetoothOff = true } == .bluetoothDenied)
    }

    @Test func bluetoothOffComesBeforeEnded() {
        #expect(state { $0.bluetoothOff = true; $0.ended = true } == .bluetoothOff)
    }

    @Test func endedComesBeforeCannotRead() {
        #expect(state { $0.ended = true; $0.sessionFailure = .refused } == .ended)
    }

    @Test func cannotReadComesBeforeConnected() {
        #expect(state { $0.sessionFailure = .refused; $0.lastReadingAt = base - 60 } == .cannotRead(.refused))
    }

    @Test func connectedComesBeforeSearching() {
        #expect(state { $0.lastReadingAt = base - 60; $0.connectedSinceLaunch = false } == .connected)
    }

    @Test func searchingComesBeforeNoSignal() {
        #expect(state { $0.lastReadingAt = base - 600; $0.connectedSinceLaunch = false } == .searching)
    }
}
