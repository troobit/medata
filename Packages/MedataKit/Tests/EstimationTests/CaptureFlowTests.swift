import Foundation
import Testing
@testable import Estimation

/// The capture flow (estimation design, Shutter gate and capture flow): one test per row of the
/// transition table, the capture-stage refusals, the step text, the status, and a property test.
struct CaptureFlowTests {
    typealias Event = CaptureFlow.Event

    // MARK: The shutter

    @Test func aTapWithTheGateEmptyAndAnotherPhotoToTakeTakesIt() {
        var flow = CaptureFlow(path: .twoView)
        _ = flow.handle(.sessionStarted(generation: 1))
        #expect(flow.handle(Flows.tap()) == [.logFired(attempt: Flows.attempt, role: .topDown), .takePhoto(.topDown)])
        #expect(flow.state == .taking(awaiting: .topDown, attempt: Flows.attempt, held: nil))
        #expect(!flow.holdsWork)
    }

    @Test func aTapWithTheGateEmptyOnTheLastPhotoEstimatesAtOnceAndStartsWhenThePhotoArrives() throws {
        var flow = CaptureFlow(path: .oneView)
        #expect(flow.handle(Flows.tap()) == [.logFired(attempt: Flows.attempt, role: .topDown), .takePhoto(.topDown)])
        guard case .estimating(let estimating) = flow.state else {
            Issue.record("not estimating: \(flow.state)")
            return
        }
        #expect(estimating.attempt == Flows.attempt)
        #expect(estimating.input == nil)
        #expect(estimating.phase == .device(.findingFood))
        #expect(flow.holdsWork)

        let started = flow.handle(.photoTaken(Flows.frame(.topDown)))
        let input = try #require(Flows.input(of: flow))
        #expect(started == [.startEstimate(input)])
        #expect(input.attempt == Flows.attempt)
        #expect(input.path == .oneView)
        #expect(input.top == Flows.frame(.topDown))
        #expect(input.oblique == nil)
    }

    @Test func theObliquePhotoIsTheLastOf2ViewAndKeepsTheTopDownsAttempt() throws {
        var flow = Flows.holdingTop()
        let fired = flow.handle(Flows.tap(Flows.oblique, attempt: Flows.otherAttempt))
        #expect(fired == [.logFired(attempt: Flows.attempt, role: .oblique), .takePhoto(.oblique)])
        let started = flow.handle(.photoTaken(Flows.frame(.oblique)))
        let input = try #require(Flows.input(of: flow))
        #expect(started == [.startEstimate(input)])
        #expect(input.attempt == Flows.attempt)
        #expect(input.path == .twoView)
        #expect(input.top == Flows.frame(.topDown))
        #expect(input.oblique == Flows.frame(.oblique))
    }

    @Test func theSettingsAreThoseReadAtTheTapThatCompletesTheCapture() throws {
        var flow = CaptureFlow(path: .oneView)
        let order = [MethodName.own, .depth]
        _ = flow.handle(.shutterTapped(Flows.readings(hasDepthSensor: false, obliqueTiltUnlocked: true), attempt: Flows.attempt, userOrder: order))
        _ = flow.handle(.photoTaken(Flows.frame(.topDown)))
        let input = try #require(Flows.input(of: flow))
        #expect(input.settings == CaptureSettings(path: .oneView, hasDepthSensor: false, obliqueTiltUnlocked: true, userOrder: order))
    }

    @Test func aTapWithTheGateNotEmptyChangesNothingInLive() {
        var flow = CaptureFlow(path: .oneView)
        let before = flow.state
        let effects = flow.handle(Flows.tap(Flows.readings(distance: 200, foodSeenAt: nil)))
        #expect(effects == [.warningHaptic, .showChip(.tooClose), .logBlocked(.tooClose)])
        #expect(flow.state == before)
    }

    @Test func aTapWhileAPhotoIsBeingTakenIsBlockedAsBusy() {
        var flow = CaptureFlow(path: .twoView)
        _ = flow.handle(Flows.tap())
        let before = flow.state
        #expect(flow.handle(Flows.tap()) == [.warningHaptic, .showChip(.busy), .logBlocked(.busy)])
        #expect(flow.state == before)
    }

    @Test func aTapInAnyOtherStateIsIgnored() {
        var waiting = CaptureFlow(path: .oneView)
        _ = waiting.handle(Flows.tap())
        var refused = Flows.estimatingOneView()
        _ = refused.handle(.estimateFinished(.refused(.noSurface, partial: nil), attempt: Flows.attempt, remoteTag: nil))
        var review = Flows.estimatingOneView()
        _ = review.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: nil))
        var denied = CaptureFlow(path: .oneView)
        _ = denied.handle(.accessChanged(granted: false))

        for var flow in [waiting, Flows.estimatingOneView(), refused, review, denied] {
            let before = flow.state
            #expect(flow.handle(Flows.tap()) == [], "\(before)")
            #expect(flow.state == before)
        }
    }

    @Test func aDoubleTapTakesOnePhoto() {
        for path in CapturePath.allCases {
            var flow = CaptureFlow(path: path)
            let effects = flow.handle(Flows.tap()) + flow.handle(Flows.tap())
            #expect(effects.count { $0 == .takePhoto(.topDown) } == 1, "\(path)")
        }
    }

    // MARK: Photos

    @Test func theTopDownPhotoOf2ViewIsHeldWhileTheObliqueIsAwaited() {
        var flow = CaptureFlow(path: .twoView)
        _ = flow.handle(.sessionStarted(generation: 1))
        _ = flow.handle(Flows.tap())
        #expect(flow.handle(.photoTaken(Flows.frame(.topDown))) == [])
        #expect(flow.state == .live(awaiting: .oblique, held: HeldTop(attempt: Flows.attempt, frame: Flows.frame(.topDown), pairBroken: false)))
        #expect(flow.awaiting == .oblique)
    }

    @Test func aPhotoNobodyIsWaitingForIsIgnored() {
        var live = CaptureFlow(path: .oneView)
        let before = live.state
        #expect(live.handle(.photoTaken(Flows.frame(.topDown))) == [])
        #expect(live.state == before)

        var taking = CaptureFlow(path: .twoView)
        _ = taking.handle(Flows.tap())
        let awaitingTop = taking.state
        #expect(taking.handle(.photoTaken(Flows.frame(.oblique))) == [])
        #expect(taking.state == awaitingTop)
    }

    @Test func aPhotoThatFailsReturnsToTheLiveCameraOrShowsTheErrorPair() {
        var taking = CaptureFlow(path: .twoView)
        _ = taking.handle(Flows.tap())
        #expect(taking.handle(.photoFailed(kind: "no frame")) == [])
        #expect(Flows.isLive(taking))

        var last = CaptureFlow(path: .oneView)
        _ = last.handle(Flows.tap())
        #expect(last.handle(.photoFailed(kind: "no frame")) == [])
        #expect(last.state == .refused(.error(kind: "no frame"), held: nil, frame: nil))
    }

    @Test func trackingLostMarksTheHeldPhotosPairAsBroken() {
        var flow = Flows.holdingTop()
        #expect(flow.handle(.trackingLost) == [])
        #expect(Flows.held(in: flow)?.pairBroken == true)

        var top = CaptureFlow(path: .oneView)
        let before = top.state
        #expect(top.handle(.trackingLost) == [])
        #expect(top.state == before)
    }

    // MARK: Capture-stage refusals

    @Test(arguments: [(54.9, false), (55.1, true), (0, false), (80, true)])
    func anObliquePhotoMoreThan30DegreesFrom25IsRefused(tilt: Double, refused: Bool) {
        var flow = Flows.holdingTop()
        _ = flow.handle(Flows.tap(Flows.readings(tilt: tilt, obliqueTiltUnlocked: true)))
        let oblique = Flows.frame(.oblique, tilt: tilt)
        let effects = flow.handle(.photoTaken(oblique))
        if refused {
            #expect(effects == [.logRefused(attempt: Flows.attempt, reason: .tooTilted)])
            #expect(flow.state == .refused(.reason(.tooTilted), held: Flows.held(in: Flows.holdingTop()), frame: oblique))
        } else {
            #expect(effects.count == 1)
            #expect(Flows.input(of: flow) != nil)
        }
    }

    @Test func trackingLostBetweenThePhotosIsRefused() {
        var broken = Flows.holdingTop()
        _ = broken.handle(.trackingLost)
        _ = broken.handle(Flows.tap(Flows.oblique))
        #expect(broken.handle(.photoTaken(Flows.frame(.oblique))) == [.logRefused(attempt: Flows.attempt, reason: .trackingLost)])
        guard case .refused(.reason(.trackingLost), let held, _) = broken.state else {
            Issue.record("not refused: \(broken.state)")
            return
        }
        #expect(held?.frame == Flows.frame(.topDown))

        var restarted = Flows.takingOblique(generation: 1)
        #expect(restarted.handle(.photoTaken(Flows.frame(.oblique, generation: 2))) == [.logRefused(attempt: Flows.attempt, reason: .trackingLost)])
    }

    @Test func tooTiltedIsCheckedBeforeTrackingLost() {
        var flow = Flows.holdingTop()
        _ = flow.handle(.trackingLost)
        _ = flow.handle(Flows.tap(Flows.readings(tilt: 70, obliqueTiltUnlocked: true)))
        #expect(flow.handle(.photoTaken(Flows.frame(.oblique, tilt: 70))) == [.logRefused(attempt: Flows.attempt, reason: .tooTilted)])
    }

    // MARK: The estimate

    @Test(arguments: Stage.allCases)
    func eachStageNamesItsStep(stage: Stage) {
        var flow = Flows.estimatingOneView()
        #expect(flow.handle(.stageStarted(stage, attempt: Flows.attempt)) == [])
        let step: EstimatingStep = switch stage {
        case .segmentTop, .segmentOblique, .foods: .findingFood
        case .volumePrepare, .volumeMeasure: .measuring
        case .nutrients, .confidence: .workingOut
        }
        guard case .estimating(let estimating) = flow.state else {
            Issue.record("not estimating")
            return
        }
        #expect(estimating.phase == .device(step))
    }

    @Test func eachStepHasItsText() {
        #expect(EstimatingPhase.device(.findingFood).text == "Finding food")
        #expect(EstimatingPhase.device(.measuring).text == "Measuring")
        #expect(EstimatingPhase.device(.workingOut).text == "Working out")
        #expect(EstimatingPhase.remote(tag: "sonnet5.5").text == "sonnet5.5")
    }

    @Test func aStageOrFinishOfAnotherAttemptChangesNothing() {
        var flow = Flows.estimatingOneView()
        let before = flow.state
        #expect(flow.handle(.stageStarted(.nutrients, attempt: Flows.otherAttempt)) == [])
        #expect(flow.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.otherAttempt, remoteTag: nil)) == [])
        #expect(flow.handle(.remoteFinished(nil, attempt: Flows.attempt)) == [])
        #expect(flow.state == before)
    }

    @Test func anEstimateOpensTheReview() throws {
        var flow = Flows.estimatingOneView()
        let input = try #require(Flows.input(of: flow))
        #expect(flow.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: nil)) == [])
        #expect(flow.state == .review(MealDraft(input: input, estimate: Flows.estimate, corrections: [], remote: nil)))
        #expect(flow.holdsWork)
    }

    @Test(arguments: RefusalReason.allCases.filter { $0.stage == .estimate })
    func aRefusalOfTheEstimateShowsItOnTheTopDownPhoto(reason: RefusalReason) {
        var flow = Flows.estimatingOneView()
        #expect(flow.handle(.estimateFinished(.refused(reason, partial: nil), attempt: Flows.attempt, remoteTag: nil)) == [])
        #expect(flow.state == .refused(.reason(reason), held: nil, frame: Flows.frame(.topDown)))
        #expect(!flow.holdsWork)
    }

    @Test(arguments: ["out of memory", nil] as [String?])
    func aFailureShowsTheErrorPair(kind: String?) {
        var flow = Flows.estimatingOneView()
        #expect(flow.handle(.estimateFinished(.failed(kind: kind), attempt: Flows.attempt, remoteTag: "sonnet5.5")) == [])
        #expect(flow.state == .refused(.error(kind: kind), held: nil, frame: Flows.frame(.topDown)))
    }

    @Test func aRemoteRequestFollowsAnEstimateOrARefusalThatAllowsOne() throws {
        let outcomes: [(EstimateOutcome, due: Bool)] = [
            (.estimate(Flows.estimate), true), (.refused(.noSurface, partial: nil), true), (.refused(.noVolume, partial: nil), true),
            (.refused(.noFood, partial: nil), false), (.failed(kind: nil), false),
        ]
        for (outcome, due) in outcomes {
            var flow = Flows.estimatingOneView()
            let input = try #require(Flows.input(of: flow))
            let effects = flow.handle(.estimateFinished(outcome, attempt: Flows.attempt, remoteTag: "sonnet5.5"))
            guard due else {
                #expect(effects == [], "\(outcome)")
                guard case .refused = flow.state else {
                    Issue.record("not refused after \(outcome)")
                    continue
                }
                continue
            }
            #expect(effects == [.startRemote(input, outcome, tag: "sonnet5.5")], "\(outcome)")
            guard case .estimating(let estimating) = flow.state else {
                Issue.record("not estimating after \(outcome)")
                continue
            }
            #expect(estimating.phase == .remote(tag: "sonnet5.5"))
            #expect(flow.holdsWork)
        }
    }

    @Test func theRemoteAnswerOpensTheReview() throws {
        var flow = Flows.estimatingOneView()
        let input = try #require(Flows.input(of: flow))
        _ = flow.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: "sonnet5.5"))
        var answered = MealDraft(input: input, estimate: Flows.estimate, corrections: [], remote: nil)
        answered.corrections = [Estimates.user(.portion(.half))]
        var withAnswer = flow
        #expect(withAnswer.handle(.remoteFinished(answered, attempt: Flows.attempt)) == [])
        #expect(withAnswer.state == .review(answered))

        // With no draft from the request, the on-device estimate is reviewed.
        #expect(flow.handle(.remoteFinished(nil, attempt: Flows.attempt)) == [])
        #expect(flow.state == .review(MealDraft(input: input, estimate: Flows.estimate, corrections: [], remote: nil)))
    }

    @Test func theRefusalStandsWithoutAnAnswerThatBecomesTheEstimate() throws {
        var flow = Flows.estimatingOneView()
        let input = try #require(Flows.input(of: flow))
        _ = flow.handle(.estimateFinished(.refused(.noScale, partial: nil), attempt: Flows.attempt, remoteTag: "sonnet5.5"))
        var answered = flow
        let draft = MealDraft(input: input, estimate: Flows.estimate, corrections: [], remote: nil)
        _ = answered.handle(.remoteFinished(draft, attempt: Flows.attempt))
        #expect(answered.state == .review(draft))

        #expect(flow.handle(.remoteFinished(nil, attempt: Flows.attempt)) == [])
        #expect(flow.state == .refused(.reason(.noScale), held: nil, frame: input.top))
    }

    // MARK: Abandoning

    @Test(arguments: [Event.closed, .leftForeground])
    func closingOrLeavingDuringAnEstimateAbandonsIt(event: Event) {
        var waiting = CaptureFlow(path: .oneView)
        _ = waiting.handle(Flows.tap())
        var remote = Flows.estimatingOneView()
        _ = remote.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: "sonnet5.5"))
        var twoView = Flows.takingOblique()
        _ = twoView.handle(.photoTaken(Flows.frame(.oblique)))

        for var flow in [waiting, Flows.estimatingOneView(), remote, Flows.takingOblique(), twoView] {
            let before = flow.state
            #expect(flow.handle(event) == [.cancelEstimate], "\(before)")
            #expect(Flows.isLive(flow), "\(before)")
            #expect(!flow.holdsWork)
        }
    }

    @Test func leavingTheForegroundDropsAHeldTopDownPhoto() {
        var flow = Flows.holdingTop()
        #expect(flow.handle(.leftForeground) == [])
        #expect(Flows.isLive(flow))
    }

    @Test func aNewSessionDropsAHeldPhotoOfAnEarlierOne() {
        var same = Flows.holdingTop(generation: 3)
        _ = same.handle(.sessionStarted(generation: 3))
        #expect(Flows.isLive(same, awaiting: .oblique, holding: true))

        var newer = Flows.holdingTop(generation: 3)
        #expect(newer.handle(.sessionStarted(generation: 4)) == [])
        #expect(Flows.isLive(newer))
        #expect(newer.sessionGeneration == 4)
    }

    // MARK: The refusal overlay's actions

    @Test func retryAfterARefusalOfTheEstimateReturnsToTheTopDownPhoto() {
        var flow = Flows.takingOblique()
        _ = flow.handle(.photoTaken(Flows.frame(.oblique)))
        _ = flow.handle(.estimateFinished(.refused(.noSurface, partial: nil), attempt: Flows.attempt, remoteTag: nil))
        #expect(flow.handle(.retry) == [])
        #expect(Flows.isLive(flow))
    }

    @Test(arguments: [RefusalReason.tooTilted, .trackingLost])
    func retryAfterAnObliqueRefusalKeepsTheTopDownWhileItsSessionIsCurrent(reason: RefusalReason) {
        let refused = {
            var flow = Flows.holdingTop()
            if reason == .trackingLost { _ = flow.handle(.trackingLost) }
            _ = flow.handle(Flows.tap(Flows.readings(tilt: 70, obliqueTiltUnlocked: true)))
            _ = flow.handle(.photoTaken(Flows.frame(.oblique, tilt: reason == .tooTilted ? 70 : 25)))
            return flow
        }

        var current = refused()
        guard case .refused(.reason(reason), _, _) = current.state else {
            Issue.record("not refused for \(reason): \(current.state)")
            return
        }
        #expect(current.handle(.retry) == [])
        #expect(current.state == .live(awaiting: .oblique, held: HeldTop(attempt: Flows.attempt, frame: Flows.frame(.topDown), pairBroken: false)))

        var restarted = refused()
        _ = restarted.handle(.sessionStarted(generation: 2))
        _ = restarted.handle(.retry)
        #expect(Flows.isLive(restarted))
    }

    @Test func cancelReturnsToTheLiveCameraWithNothingKept() {
        var flow = Flows.holdingTop()
        _ = flow.handle(.trackingLost)
        _ = flow.handle(Flows.tap(Flows.oblique))
        _ = flow.handle(.photoTaken(Flows.frame(.oblique)))
        #expect(flow.handle(.cancel) == [])
        #expect(Flows.isLive(flow))
    }

    @Test func useTwoViewSelects2ViewFromA1ViewRefusal() {
        var flow = Flows.estimatingOneView()
        _ = flow.handle(.estimateFinished(.refused(.noScale, partial: nil), attempt: Flows.attempt, remoteTag: nil))
        #expect(flow.handle(.useTwoView) == [])
        #expect(flow.path == .twoView)
        #expect(Flows.isLive(flow))

        var twoView = Flows.takingOblique()
        _ = twoView.handle(.photoTaken(Flows.frame(.oblique)))
        _ = twoView.handle(.estimateFinished(.refused(.noCard, partial: nil), attempt: Flows.attempt, remoteTag: nil))
        let before = twoView.state
        #expect(twoView.handle(.useTwoView) == [])
        #expect(twoView.state == before)
    }

    // MARK: The review

    @Test func retakeDropsTheDraftAndReturnsToTheLiveCamera() {
        var flow = Flows.estimatingOneView()
        _ = flow.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: nil))
        #expect(flow.handle(.retake) == [])
        #expect(Flows.isLive(flow))
        #expect(!flow.holdsWork)
    }

    @Test(arguments: [Event.discard, .recorded])
    func discardOrRecordedClosesTheSurface(event: Event) {
        var flow = Flows.estimatingOneView()
        _ = flow.handle(.estimateFinished(.estimate(Flows.estimate), attempt: Flows.attempt, remoteTag: nil))
        #expect(flow.handle(event) == [.closeSurface])
    }

    // MARK: Access and path

    @Test func deniedAccessShowsDeniedUntilItIsGranted() {
        var flow = CaptureFlow(path: .oneView)
        _ = flow.handle(.accessChanged(granted: false))
        #expect(flow.state == .denied)
        #expect(flow.awaiting == nil)
        _ = flow.handle(.accessChanged(granted: true))
        #expect(Flows.isLive(flow))
    }

    @Test func changingThePathStartsTheCaptureAgain() {
        var flow = Flows.holdingTop()
        #expect(flow.handle(.pathChanged(.oneView)) == [])
        #expect(flow.path == .oneView)
        #expect(Flows.isLive(flow))

        var estimating = Flows.estimatingOneView()
        _ = estimating.handle(.pathChanged(.twoView))
        #expect(estimating.path == .oneView)
    }

    // MARK: Status and level

    @Test func oneStatusShowsInThePriorityOfCaptureMd() {
        let awaitingOblique = Flows.holdingTop()
        let offTarget = { (tracking: Tracking) in Flows.readings(tracking: tracking, tilt: 50) }
        #expect(awaitingOblique.status(offTarget(.initialising), chip: .tooFar) == .initialising)
        #expect(awaitingOblique.status(offTarget(.lost), chip: .tooFar) == .holdSteady)
        var takingTop = CaptureFlow(path: .twoView)
        _ = takingTop.handle(Flows.tap())
        #expect(takingTop.status(offTarget(.normal), chip: .busy) == .capturing)
        #expect(takingTop.status(offTarget(.lost), chip: .busy) == .holdSteady)
        #expect(awaitingOblique.status(offTarget(.normal), chip: .tooFar) == .blocked(.tooFar))
        #expect(awaitingOblique.status(offTarget(.normal), chip: nil) == .offTarget)
        #expect(awaitingOblique.status(Flows.readings(tilt: 30), chip: nil) == nil)
        #expect(awaitingOblique.status(Flows.readings(tilt: 30.1), chip: nil) == .offTarget)

        // The top-down photo's tilt is never a status, and nothing shows outside the live camera.
        #expect(CaptureFlow(path: .twoView).status(Flows.readings(tilt: 50), chip: nil) == nil)
        #expect(Flows.estimatingOneView().status(Flows.readings(tracking: .lost), chip: nil) == nil)
    }

    @Test(arguments: [(PhotoRole.topDown, 5.0, Level.onTarget), (.topDown, 5.1, .offTarget), (.oblique, 20, .onTarget), (.oblique, 30, .onTarget), (.oblique, 30.1, .offTarget), (.oblique, 19.9, .offTarget)])
    func theLevelIsOnTargetWithin5Degrees(role: PhotoRole, tilt: Double, level: Level) {
        #expect(Level(tilt: tilt, awaiting: role) == level)
    }

    // MARK: Property test

    /// Seeded random events: at most one `takePhoto` between `live` states; no `startEstimate` while
    /// the gate fails; `closed` or `leftForeground` in `estimating` always ends in `live(topDown)` with
    /// nothing held; every blocked tap yields exactly one `logBlocked`.
    @Test(arguments: 1...40)
    func randomEventsKeepTheFlowsPromises(seed: UInt64) {
        var random = Seeded(seed)
        var flow = CaptureFlow(path: Bool.random(using: &random) ? .oneView : .twoView)
        var generation = 1
        _ = flow.handle(.sessionStarted(generation: generation))
        var takesSinceLive = 0
        var lastPhotoFired = false

        for step in 0..<300 {
            let event = Self.randomEvent(for: flow, generation: &generation, &random)
            let context: Comment = "seed \(seed), step \(step): \(event) in \(flow.state)"
            let wasEstimating = if case .estimating = flow.state { true } else { false }
            let wasShowingTheShutter = if case .live = flow.state { true } else if case .taking = flow.state { true } else { false }
            var gateFailed = false
            if case .shutterTapped(let readings, _, _) = event {
                gateFailed = !ShutterGate.failing(flow.gateInput(readings)).isEmpty
            }

            let effects = flow.handle(event)

            takesSinceLive += effects.count { if case .takePhoto = $0 { true } else { false } }
            #expect(takesSinceLive <= 1, context)
            let blocked = effects.count { if case .logBlocked = $0 { true } else { false } }
            if case .shutterTapped = event {
                if gateFailed {
                    #expect(!effects.contains { if case .takePhoto = $0 { true } else { false } }, context)
                    #expect(blocked == (wasShowingTheShutter ? 1 : 0), context)
                } else {
                    #expect(blocked == 0, context)
                }
                if effects.contains(where: { if case .takePhoto = $0 { true } else { false } }), case .estimating = flow.state {
                    lastPhotoFired = true
                }
            } else {
                #expect(blocked == 0, context)
            }
            if effects.contains(where: { if case .startEstimate = $0 { true } else { false } }) {
                #expect(lastPhotoFired, context)
                lastPhotoFired = false
            }
            if wasEstimating, case .closed = event {
                #expect(Flows.isLive(flow), context)
            }
            if wasEstimating, case .leftForeground = event {
                #expect(Flows.isLive(flow), context)
            }
            if case .live = flow.state {
                takesSinceLive = 0
                lastPhotoFired = false
            }
        }
    }

    static let attempts = [Flows.attempt, Flows.otherAttempt, UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!]

    /// A random event, mostly one the flow could meet in its state.
    static func randomEvent(for flow: CaptureFlow, generation: inout Int, _ random: inout Seeded) -> Event {
        let current = Self.attempt(of: flow) ?? attempts[Int.random(in: 0..<attempts.count, using: &random)]
        let attempt = Int.random(in: 0..<5, using: &random) == 0 ? attempts[Int.random(in: 0..<attempts.count, using: &random)] : current
        let tag: String? = Bool.random(using: &random) ? "sonnet5.5" : nil
        switch Int.random(in: 0..<100, using: &random) {
        case 0..<35:
            let readings = LiveReadings(
                tracking: [Tracking.normal, .normal, .normal, .initialising, .lost][Int.random(in: 0..<5, using: &random)],
                distance: [nil, 200, 300, 350, 450, 600][Int.random(in: 0..<6, using: &random)],
                tilt: Double.random(in: 0..<70, using: &random),
                foodSeenAt: [nil, Flows.now, Flows.now - 0.5, Flows.now - 1][Int.random(in: 0..<4, using: &random)],
                cardSeenAt: [nil, Flows.now, Flows.now - 1][Int.random(in: 0..<3, using: &random)], at: Flows.now,
                hasDepthSensor: Bool.random(using: &random), obliqueTiltUnlocked: Bool.random(using: &random)
            )
            return .shutterTapped(readings, attempt: attempts[Int.random(in: 0..<attempts.count, using: &random)], userOrder: nil)
        case 35..<50:
            let role = Int.random(in: 0..<5, using: &random) == 0 ? (Bool.random(using: &random) ? .topDown : .oblique) : (Self.awaitedPhoto(of: flow) ?? .topDown)
            let photoGeneration = Int.random(in: 0..<5, using: &random) == 0 ? generation + 1 : generation
            return .photoTaken(Flows.frame(role, generation: photoGeneration, tilt: Double.random(in: 0..<70, using: &random)))
        case 50..<53: return .photoFailed(kind: nil)
        case 53..<57:
            generation += 1
            return .sessionStarted(generation: generation)
        case 57..<61: return .trackingLost
        case 61..<66: return .stageStarted(Stage.allCases[Int.random(in: 0..<Stage.allCases.count, using: &random)], attempt: attempt)
        case 66..<76:
            let outcomes: [EstimateOutcome] = [
                .estimate(Flows.estimate), .refused(RefusalReason.allCases[Int.random(in: 0..<8, using: &random)], partial: nil), .failed(kind: nil),
            ]
            return .estimateFinished(outcomes[Int.random(in: 0..<3, using: &random)], attempt: attempt, remoteTag: tag)
        case 76..<80:
            let draft = Flows.input(of: flow).map { MealDraft(input: $0, estimate: Flows.estimate, corrections: [], remote: nil) }
            return .remoteFinished(Bool.random(using: &random) ? draft : nil, attempt: attempt)
        case 80..<83: return .closed
        case 83..<86: return .leftForeground
        case 86..<89: return .retry
        case 89..<91: return .cancel
        case 91..<93: return .useTwoView
        case 93..<95: return .retake
        case 95..<96: return .discard
        case 96..<97: return .recorded
        case 97..<99: return .pathChanged(Bool.random(using: &random) ? .oneView : .twoView)
        default: return .accessChanged(granted: Int.random(in: 0..<4, using: &random) != 0)
        }
    }

    static func attempt(of flow: CaptureFlow) -> UUID? {
        switch flow.state {
        case .estimating(let estimating): estimating.attempt
        case .taking(_, let attempt, _): attempt
        default: Flows.held(in: flow)?.attempt
        }
    }

    static func awaitedPhoto(of flow: CaptureFlow) -> PhotoRole? {
        switch flow.state {
        case .taking(let role, _, _), .live(let role, _): role
        case .estimating(let estimating): estimating.held == nil ? .topDown : .oblique
        default: nil
        }
    }
}
