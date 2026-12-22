import Foundation
import Testing
@testable import Estimation

/// The shutter's conditions (2.1, 13.9): one case per row of the table in section 2, each boundary
/// included, the failing list in the table's order.
struct ShutterGateTests {
    typealias Input = GateInput

    @Test(arguments: [PhotoRole.topDown, .oblique], [CapturePath.oneView, .twoView])
    func nothingFailsWhenEveryConditionHolds(role: PhotoRole, path: CapturePath) {
        guard path == .twoView || role == .topDown else { return }
        #expect(ShutterGate.failing(Flows.passing(role, path: path, hasDepthSensor: false)).isEmpty)
    }

    @Test func trackingNotEstablishedFails() {
        var input = Flows.passing()
        input.trackingEstablished = false
        #expect(ShutterGate.failing(input) == [.tracking])
    }

    @Test func aPhotoBeingTakenOrAnEstimateRunningFails() {
        var input = Flows.passing()
        input.busy = true
        #expect(ShutterGate.failing(input) == [.busy])
    }

    @Test(arguments: [
        (250.0, [ShutterCondition]()), (249.9, [.tooClose]), (500, []), (500.1, [.tooFar]), (120, [.tooClose]), (900, [.tooFar]),
    ])
    func theFoodIs25To50CentimetresAway(distance: Double, failing: [ShutterCondition]) {
        for role in PhotoRole.allCases {
            var input = Flows.passing(role, path: .twoView)
            input.distance = distance
            #expect(ShutterGate.failing(input) == failing, "\(role)")
        }
    }

    @Test func anUnknownDistanceIsNotWithinRange() {
        var input = Flows.passing()
        input.distance = nil
        #expect(ShutterGate.failing(input) == [.tooFar])
    }

    @Test(arguments: [(0.75, true), (0.751, false), (0, true)])
    func foodSeenWithinTheLast750MillisecondsForTheTopDownPhoto(age: Double, passes: Bool) {
        var input = Flows.passing()
        input.foodSeenAt = Flows.now - age
        #expect(ShutterGate.failing(input) == (passes ? [] : [.noFood]))
    }

    @Test func noFoodSeenFailsTheTopDownPhotoOnly() {
        var top = Flows.passing()
        top.foodSeenAt = nil
        #expect(ShutterGate.failing(top) == [.noFood])
        var oblique = Flows.passing(.oblique, path: .twoView)
        oblique.foodSeenAt = nil
        #expect(ShutterGate.failing(oblique).isEmpty)
    }

    @Test(arguments: [(10.0, true), (9.9, false), (25, true), (40, true), (40.1, false), (-3, false)])
    func theObliqueTiltIsWithin15DegreesOf25(tilt: Double, passes: Bool) {
        var input = Flows.passing(.oblique, path: .twoView)
        input.tilt = tilt
        #expect(ShutterGate.failing(input) == (passes ? [] : [.tilt]))
    }

    @Test(arguments: [0.0, 14.9, 40, 89])
    func theTopDownTiltGatesNothing(tilt: Double) {
        for path in CapturePath.allCases {
            var input = Flows.passing(.topDown, path: path)
            input.tilt = tilt
            #expect(ShutterGate.failing(input).isEmpty)
        }
    }

    @Test(arguments: [(0.75, true), (0.751, false)])
    func aCardSeenWithinTheLast750MillisecondsIn2ViewWithNoDepthSensor(age: Double, passes: Bool) {
        var input = Flows.passing(.topDown, path: .twoView, hasDepthSensor: false)
        input.cardSeenAt = Flows.now - age
        #expect(ShutterGate.failing(input) == (passes ? [] : [.noCard]))
    }

    @Test func theCardRowAppliesOnlyToTheTopDownPhotoOf2ViewWithNoDepthSensor() {
        var applies = Flows.passing(.topDown, path: .twoView, hasDepthSensor: false)
        applies.cardSeenAt = nil
        #expect(ShutterGate.failing(applies) == [.noCard])

        var withDepth = applies
        withDepth.hasDepthSensor = true
        #expect(ShutterGate.failing(withDepth).isEmpty)

        var oneView = applies
        oneView.path = .oneView
        #expect(ShutterGate.failing(oneView).isEmpty)

        var oblique = Flows.passing(.oblique, path: .twoView, hasDepthSensor: false)
        oblique.cardSeenAt = nil
        #expect(ShutterGate.failing(oblique).isEmpty)
    }

    @Test func theFailingListKeepsTheTablesOrder() {
        var top = Input(
            awaiting: .topDown, path: .twoView, trackingEstablished: false, busy: true, distance: 100, tilt: 0, foodSeenAt: nil,
            cardSeenAt: nil, at: Flows.now, hasDepthSensor: false, obliqueTiltUnlocked: false
        )
        #expect(ShutterGate.failing(top) == [.tracking, .busy, .tooClose, .noFood, .noCard])
        top.distance = 600
        #expect(ShutterGate.failing(top) == [.tracking, .busy, .tooFar, .noFood, .noCard])

        let oblique = Input(
            awaiting: .oblique, path: .twoView, trackingEstablished: false, busy: true, distance: 600, tilt: 70, foodSeenAt: nil,
            cardSeenAt: nil, at: Flows.now, hasDepthSensor: false, obliqueTiltUnlocked: false
        )
        #expect(ShutterGate.failing(oblique) == [.tracking, .busy, .tooFar, .tilt])
    }

    @Test func obliqueTiltUnlockedRemovesOnlyTheTiltRow() {
        var oblique = Input(
            awaiting: .oblique, path: .twoView, trackingEstablished: false, busy: true, distance: 600, tilt: 70, foodSeenAt: nil,
            cardSeenAt: nil, at: Flows.now, hasDepthSensor: false, obliqueTiltUnlocked: true
        )
        #expect(ShutterGate.failing(oblique) == [.tracking, .busy, .tooFar])
        oblique.tilt = -40
        #expect(ShutterGate.failing(oblique) == [.tracking, .busy, .tooFar])

        var top = Input(
            awaiting: .topDown, path: .twoView, trackingEstablished: false, busy: true, distance: 100, tilt: 70, foodSeenAt: nil,
            cardSeenAt: nil, at: Flows.now, hasDepthSensor: false, obliqueTiltUnlocked: true
        )
        #expect(ShutterGate.failing(top) == [.tracking, .busy, .tooClose, .noFood, .noCard])
        top.obliqueTiltUnlocked = false
        #expect(ShutterGate.failing(top) == [.tracking, .busy, .tooClose, .noFood, .noCard])
    }
}
