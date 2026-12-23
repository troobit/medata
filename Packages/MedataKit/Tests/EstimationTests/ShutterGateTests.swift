import Foundation
import Testing
@testable import Estimation

/// `ShutterGate`: the conditions of the shutter (estimation 2.1), each at its boundary.
struct ShutterGateTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A live view in which every condition holds, for either photo.
    static func passing(_ awaiting: PhotoRole = .topDown, path: CapturePath = .oneView) -> GateInput {
        GateInput(
            awaiting: awaiting, path: path, trackingEstablished: true, busy: false, distance: 350, tilt: awaiting.targetTilt,
            foodSeenAt: now, cardSeenAt: now, at: now, hasDepthSensor: true, obliqueTiltUnlocked: false
        )
    }

    private func failing(_ awaiting: PhotoRole = .topDown, path: CapturePath = .oneView, _ change: (inout GateInput) -> Void) -> [ShutterCondition] {
        var input = Self.passing(awaiting, path: path)
        change(&input)
        return ShutterGate.failing(input)
    }

    @Test func nothingFailsWhenEveryConditionHolds() {
        #expect(ShutterGate.failing(Self.passing()).isEmpty)
        #expect(ShutterGate.failing(Self.passing(.topDown, path: .twoView)).isEmpty)
        #expect(ShutterGate.failing(Self.passing(.oblique, path: .twoView)).isEmpty)
    }

    @Test func trackingAndBusy() {
        #expect(failing { $0.trackingEstablished = false } == [.tracking])
        #expect(failing { $0.busy = true } == [.busy])
    }

    @Test func theFoodIs25To50CentimetresAway() {
        #expect(failing { $0.distance = 250 }.isEmpty)
        #expect(failing { $0.distance = 249.9 } == [.tooClose])
        #expect(failing { $0.distance = 500 }.isEmpty)
        #expect(failing { $0.distance = 500.1 } == [.tooFar])
        // A distance that cannot be measured is beyond reach.
        #expect(failing { $0.distance = nil } == [.tooFar])
        #expect(failing(.oblique, path: .twoView) { $0.distance = 100 } == [.tooClose])
    }

    @Test func foodWasSeenWithinThe750MillisecondsBeforeTheTopDownPhoto() {
        #expect(failing { $0.foodSeenAt = Self.now - 0.75 }.isEmpty)
        #expect(failing { $0.foodSeenAt = Self.now - 0.751 } == [.noFood])
        #expect(failing { $0.foodSeenAt = nil } == [.noFood])
        // The oblique photo does not ask for it.
        #expect(failing(.oblique, path: .twoView) { $0.foodSeenAt = nil }.isEmpty)
    }

    @Test func theObliqueTiltIsWithin15DegreesOf25() {
        for tilt in [10.0, 25, 40] {
            #expect(failing(.oblique, path: .twoView) { $0.tilt = tilt }.isEmpty)
        }
        for tilt in [9.9, 40.1] {
            #expect(failing(.oblique, path: .twoView) { $0.tilt = tilt } == [.tilt])
        }
    }

    @Test func theTopDownTiltGatesNothing() {
        #expect(failing { $0.tilt = 60 }.isEmpty)
        #expect(failing(.topDown, path: .twoView) { $0.tilt = 60 }.isEmpty)
    }

    @Test func theCardIsAskedOnlyOfTheTopDownPhotoOf2ViewWithNoDepthSensor() {
        func noCard(_ input: inout GateInput) {
            input.cardSeenAt = nil
            input.hasDepthSensor = false
        }
        #expect(failing(.topDown, path: .twoView, noCard) == [.noCard])
        #expect(failing(.topDown, path: .oneView, noCard).isEmpty)
        #expect(failing(.oblique, path: .twoView, noCard).isEmpty)
        #expect(failing(.topDown, path: .twoView) { $0.cardSeenAt = nil }.isEmpty)
        #expect(failing(.topDown, path: .twoView) {
            $0.hasDepthSensor = false
            $0.cardSeenAt = Self.now - 0.75
        }.isEmpty)
        #expect(failing(.topDown, path: .twoView) {
            $0.hasDepthSensor = false
            $0.cardSeenAt = Self.now - 0.751
        } == [.noCard])
    }

    @Test func theUnlockRemovesOnlyTheTiltRow() {
        let failing = failing(.oblique, path: .twoView) {
            $0.trackingEstablished = false
            $0.busy = true
            $0.distance = 600
            $0.tilt = 80
            $0.obliqueTiltUnlocked = true
        }
        #expect(failing == [.tracking, .busy, .tooFar])
    }

    @Test func theListKeepsTheTablesOrder() {
        let top = failing(.topDown, path: .twoView) {
            $0.trackingEstablished = false
            $0.busy = true
            $0.distance = 100
            $0.foodSeenAt = nil
            $0.cardSeenAt = nil
            $0.hasDepthSensor = false
        }
        #expect(top == [.tracking, .busy, .tooClose, .noFood, .noCard])
        let oblique = failing(.oblique, path: .twoView) {
            $0.trackingEstablished = false
            $0.busy = true
            $0.distance = 600
            $0.tilt = 0
        }
        #expect(oblique == [.tracking, .busy, .tooFar, .tilt])
    }

    @Test func eachConditionHasTheChipOfCaptureMd() {
        #expect(ShutterCondition.allCases.map(\.chip) == [
            "hold steady", "wait", "too close", "too far", "No food in view", "Target 25°", "No card in view",
        ])
    }

    @Test func theLevelIsOnTargetWithin5DegreesOfTheAwaitedPhotosTarget() {
        #expect(Level.onTarget(tilt: 5, awaiting: .topDown))
        #expect(!Level.onTarget(tilt: 5.1, awaiting: .topDown))
        #expect(Level.onTarget(tilt: 20, awaiting: .oblique))
        #expect(Level.onTarget(tilt: 30, awaiting: .oblique))
        #expect(!Level.onTarget(tilt: 19.9, awaiting: .oblique))
        #expect(!Level.onTarget(tilt: 30.1, awaiting: .oblique))
    }

    @Test func theLevelIsOnTargetWhileTheDeviationsLengthIsWithin5Degrees() {
        #expect(Level.onTarget(Tilt.Deviation(across: 0, along: 0)))
        #expect(Level.onTarget(Tilt.Deviation(across: 3, along: 4)))
        #expect(Level.onTarget(Tilt.Deviation(across: -3, along: -4)))
        #expect(!Level.onTarget(Tilt.Deviation(across: 3, along: 4.1)))
    }
}
