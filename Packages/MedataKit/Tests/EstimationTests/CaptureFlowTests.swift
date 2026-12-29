import Foundation
import Testing
@testable import Estimation

/// `CaptureFlow`: one test for each row of the design's transition table, the capture-stage
/// refusals, the status and a property test over seeded random events.
struct CaptureFlowTests {
    private let attempt = UUID()
    private let estimate: Estimate

    init() throws {
        let database = try Fixtures.foodDatabase()
        estimate = TestMeal.estimate([TestMeal.food(1, "white_rice", volume: 100, in: database)], in: database)
    }

    // MARK: support

    /// A frame looking `tilt` degrees away from straight down.
    static func frame(_ role: PhotoRole = .topDown, tilt: Double = 0, generation: Int = 1) -> CapturedFrame {
        let down = RigidTransform(xAxis: Vector3(1, 0, 0), yAxis: Vector3(0, 0, 1), zAxis: Vector3(0, -1, 0), translation: Vector3(0, 350, 0))
        let size = PixelSize(width: 4, height: 3)
        return CapturedFrame(
            role: role, takenAt: Date(timeIntervalSince1970: 1_800_000_000), photo: Data([UInt8(generation)]), size: size,
            lens: LensParameters(fx: 3, fy: 3, cx: 2, cy: 1.5, size: size),
            pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: tilt) * down), depth: nil,
            sessionGeneration: generation, displayOrientation: .right
        )
    }

    private func tap(_ change: (inout GateInput) -> Void = { _ in }, attempt: UUID? = nil, remoteTag: String? = nil) -> CaptureFlow.Event {
        var gate = ShutterGateTests.passing()
        // The oblique photo's tilt holds too; the top-down's gates nothing.
        gate.tilt = 25
        change(&gate)
        let settings = CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: gate.obliqueTiltUnlocked)
        return .shutterTapped(CaptureFlow.Tap(gate: gate, settings: settings, attempt: attempt ?? self.attempt, remoteTag: remoteTag))
    }

    /// A flow taken through `events`, whose effects are dropped.
    private func flow(_ path: CapturePath = .oneView, _ events: CaptureFlow.Event...) -> CaptureFlow {
        var flow = CaptureFlow(path: path)
        for event in events {
            _ = flow.handle(event)
        }
        return flow
    }

    private func input(_ flow: CaptureFlow) throws -> CaptureInput {
        guard case .estimating(.some(let input), _) = flow.state else {
            throw Unexpected(state: flow.state)
        }
        return input
    }

    private struct Unexpected: Error {
        let state: CaptureFlow.State
    }

    private let top = CaptureFlowTests.frame()
    private let oblique = CaptureFlowTests.frame(.oblique, tilt: 25)
    private let live = CaptureFlow.State.live(awaiting: .topDown, heldTop: nil)

    /// 1-view, estimating on the device with the photo in.
    private func estimating(remoteTag: String? = nil) -> CaptureFlow {
        flow(.oneView, tap(remoteTag: remoteTag), .photoTaken(top))
    }

    /// 2-view, with the top-down photo held.
    private func holding() -> CaptureFlow {
        flow(.twoView, tap(), .photoTaken(top))
    }

    // MARK: the card

    @Test func theCardFoundInTheTopDownPhotoGoesIntoTheTwoViewInputAndIsDroppedWithTheCapture() throws {
        let card = CardCorners(points: [PixelPoint(x: 1, y: 1), PixelPoint(x: 2, y: 1), PixelPoint(x: 2, y: 2), PixelPoint(x: 1, y: 2)])
        var flow = flow(.twoView, tap(), .photoTaken(top, card: card), tap(), .photoTaken(oblique))
        #expect(try input(flow).card == card)

        // A refusal of the pair keeps the card with the held photo.
        flow = self.flow(.twoView, tap(), .photoTaken(top, card: card), .trackingLost, tap(), .photoTaken(oblique), .retry(sessionGeneration: 1), tap(), .photoTaken(oblique))
        #expect(try input(flow).card == card)

        // The next capture starts with none, and 1-view takes none.
        _ = flow.handle(.closed)
        for event in [tap(), .photoTaken(top), tap(), .photoTaken(oblique)] { _ = flow.handle(event) }
        #expect(try input(flow).card == nil)
        #expect(try input(self.flow(.oneView, tap(), .photoTaken(top, card: card))).card == nil)
    }

    // MARK: the shutter

    @Test func itStartsLiveAtTheTopDownPhotoWithNothingHeld() {
        let flow = CaptureFlow(path: .twoView)
        #expect(flow.state == live)
        #expect(flow.path == .twoView)
        #expect(!flow.busy)
    }

    @Test func aTapWithMorePhotosToTakeIsTaking() {
        var flow = CaptureFlow(path: .twoView)
        #expect(flow.handle(tap()) == [.logFired(attempt: attempt, role: .topDown), .takePhoto(.topDown)])
        #expect(flow.state == .taking(awaiting: .topDown, heldTop: nil))
        #expect(flow.busy)
    }

    @Test func aTapForTheLastPhotoIsEstimatingAtOnceAndTheEstimateStartsWhenTheFrameArrives() throws {
        var flow = CaptureFlow(path: .oneView)
        #expect(flow.handle(tap()) == [.logFired(attempt: attempt, role: .topDown), .takePhoto(.topDown)])
        #expect(flow.state == .estimating(input: nil, phase: .device(.findingFood)))

        let effects = flow.handle(.photoTaken(top))
        let input = try input(flow)
        #expect(effects == [.startEstimate(input)])
        #expect(input == CaptureInput(
            attempt: attempt, path: .oneView, top: top, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: true, obliqueTiltUnlocked: false)
        ))
    }

    @Test func aTapWhileTheGateFailsChangesNothingAndShowsTheFirstConditionsChip() {
        var flow = CaptureFlow(path: .oneView)
        let blocked = tap {
            $0.distance = 100
            $0.foodSeenAt = nil
        }
        #expect(flow.handle(blocked) == [.warningHaptic, .showChip(.tooClose), .logBlocked(.tooClose)])
        #expect(flow.state == live)

        // While a photo is being taken the shutter is busy.
        flow = self.flow(.twoView, tap())
        let taking = flow.state
        #expect(flow.handle(tap()) == [.warningHaptic, .showChip(.busy), .logBlocked(.busy)])
        #expect(flow.state == taking)
    }

    @Test func aTapInAnyOtherStateIsIgnored() {
        var denied = flow(.oneView, .cameraDenied)
        var estimating = estimating()
        var refused = flow(.oneView, tap(), .photoTaken(top), .estimateFinished(.refused(.noSurface, partial: nil)))
        var review = flow(.oneView, tap(), .photoTaken(top), .estimateFinished(.estimate(estimate)))
        for index in 0..<4 {
            let before = [denied, estimating, refused, review][index]
            let effects = [denied.handle(tap()), estimating.handle(tap()), refused.handle(tap()), review.handle(tap())][index]
            #expect(effects.isEmpty)
            #expect([denied, estimating, refused, review][index] == before)
        }
    }

    @Test func aDoubleTapTakesOnePhoto() {
        for path in CapturePath.allCases {
            var flow = CaptureFlow(path: path)
            let effects = flow.handle(tap()) + flow.handle(tap())
            #expect(effects.filter { $0 == .takePhoto(.topDown) }.count == 1)
        }
    }

    // MARK: 2-view

    @Test func theTopDownPhotoOf2ViewIsHeldAndTheObliqueAwaited() {
        var flow = flow(.twoView, tap())
        #expect(flow.handle(.photoTaken(top)).isEmpty)
        #expect(flow.state == .live(awaiting: .oblique, heldTop: top))
        #expect(flow.awaiting == .oblique)
    }

    @Test func theObliquePhotoStartsTheEstimateOfThePair() throws {
        var flow = holding()
        // The second tap's own attempt and settings are not read: the first tap's hold for the capture.
        #expect(flow.handle(tap(attempt: UUID())) == [.logFired(attempt: attempt, role: .oblique), .takePhoto(.oblique)])
        #expect(flow.state == .estimating(input: nil, phase: .device(.findingFood)))
        let effects = flow.handle(.photoTaken(oblique))
        let input = try input(flow)
        #expect(effects == [.startEstimate(input)])
        #expect(input.attempt == attempt)
        #expect(input.path == .twoView)
        #expect(input.settings.path == .twoView)
        #expect(input.top == top)
        #expect(input.oblique == oblique)
    }

    @Test func theObliquePhotoIsRefusedAsTooTiltedBeyond30DegreesFrom25() {
        for (tilt, refused) in [(55.0, false), (55.5, true), (0.0, false)] {
            var flow = holding()
            _ = flow.handle(tap { $0.obliqueTiltUnlocked = true })
            let effects = flow.handle(.photoTaken(Self.frame(.oblique, tilt: tilt)))
            if refused {
                #expect(effects == [.logRefused(attempt: attempt, .tooTilted)])
                #expect(flow.state == .refused(.reason(.tooTilted), heldTop: top))
            } else {
                #expect(effects.count == 1)
                #expect(flow.busy)
            }
        }
    }

    @Test func trackingLostWhileTheTopDownIsHeldRefusesThePair() {
        var flow = holding()
        #expect(flow.handle(.trackingLost).isEmpty)
        #expect(flow.state == .live(awaiting: .oblique, heldTop: top))
        _ = flow.handle(tap())
        #expect(flow.handle(.photoTaken(oblique)) == [.logRefused(attempt: attempt, .trackingLost)])
        #expect(flow.state == .refused(.reason(.trackingLost), heldTop: top))
    }

    @Test func photosOfTwoSessionGenerationsAreRefusedAsTrackingLost() {
        var flow = holding()
        _ = flow.handle(tap())
        #expect(flow.handle(.photoTaken(Self.frame(.oblique, tilt: 25, generation: 2))) == [.logRefused(attempt: attempt, .trackingLost)])
        #expect(flow.state == .refused(.reason(.trackingLost), heldTop: top))
    }

    @Test func trackingLostWhileTheTopDownIsBeingTakenOrTheObliqueAwaitedRefusesThePair() {
        // Lost while the top-down photo was being made.
        var taking = flow(.twoView, tap())
        _ = taking.handle(.trackingLost)
        _ = taking.handle(.photoTaken(top))
        _ = taking.handle(tap())
        #expect(taking.handle(.photoTaken(oblique)) == [.logRefused(attempt: attempt, .trackingLost)])
        // Lost after the oblique photo's tap, before the photo arrived.
        var awaiting = holding()
        _ = awaiting.handle(tap())
        _ = awaiting.handle(.trackingLost)
        #expect(awaiting.handle(.photoTaken(oblique)) == [.logRefused(attempt: attempt, .trackingLost)])
    }

    @Test func trackingLostWithNothingHeldMarksNothing() throws {
        var flow = CaptureFlow(path: .twoView)
        _ = flow.handle(.trackingLost)
        _ = flow.handle(tap())
        _ = flow.handle(.photoTaken(top))
        _ = flow.handle(tap())
        _ = flow.handle(.photoTaken(oblique))
        _ = try input(flow)
    }

    // MARK: the estimate

    @Test func eachStageMapsToItsStepText() throws {
        var flow = estimating()
        let input = try input(flow)
        let steps: [(Stage, String)] = [
            (.segmentTop, "Finding food"), (.segmentOblique, "Finding food"), (.foods, "Finding food"),
            (.volumePrepare, "Measuring"), (.volumeMeasure, "Measuring"), (.nutrients, "Working out"), (.confidence, "Working out"),
        ]
        #expect(steps.map(\.0) == Stage.allCases)
        for (stage, text) in steps {
            #expect(flow.handle(.stageStarted(stage)).isEmpty)
            guard case .estimating(input, let phase) = flow.state else {
                Issue.record("not estimating: \(flow.state)")
                return
            }
            #expect(phase.stepText == text)
        }
        #expect(CaptureFlow.Phase.remote(tag: "sonnet5.5").stepText == "sonnet5.5")
        // Outside the on-device phase a stage changes nothing.
        var live = CaptureFlow(path: .oneView)
        _ = live.handle(.stageStarted(.foods))
        #expect(live.state == self.live)
    }

    @Test func anEstimateOpensTheReview() throws {
        var flow = estimating()
        let input = try input(flow)
        #expect(flow.handle(.estimateFinished(.estimate(estimate))).isEmpty)
        #expect(flow.state == .review(MealDraft(estimate: estimate, input: input)))
    }

    @Test func aRefusalAndAFailureShowTheOverlay() {
        var refused = estimating()
        #expect(refused.handle(.estimateFinished(.refused(.noScale, partial: estimate))).isEmpty)
        #expect(refused.state == .refused(.reason(.noScale), heldTop: nil))

        var failed = estimating()
        _ = failed.handle(.estimateFinished(.failed(kind: "out of memory", partial: nil)))
        #expect(failed.state == .refused(.error(kind: "out of memory"), heldTop: nil))
    }

    @Test func aPhotoThatCannotBeMadeShowsTheErrorPairAndIsLogged() {
        var flow = flow(.oneView, tap())
        #expect(flow.handle(.photoFailed(kind: "photo.failed")) == [.logFailed(attempt: attempt, kind: "photo.failed")])
        #expect(flow.state == .refused(.error(kind: "photo.failed"), heldTop: nil))
        var taking = self.flow(.twoView, tap())
        #expect(taking.handle(.photoFailed(kind: nil)) == [.logFailed(attempt: attempt, kind: nil)])
        #expect(taking.state == .refused(.error(kind: nil), heldTop: nil))
        _ = taking.handle(.retry(sessionGeneration: 1))
        #expect(taking.state == live)
    }

    @Test func aFailedObliquePhotoKeepsTheTopDownForRetryWhileTheSessionRuns() {
        var flow = holding()
        _ = flow.handle(tap())
        _ = flow.handle(.photoFailed(kind: nil))
        #expect(flow.state == .refused(.error(kind: nil), heldTop: top))
        var restarted = flow
        _ = flow.handle(.retry(sessionGeneration: 1))
        #expect(flow.state == .live(awaiting: .oblique, heldTop: top))
        _ = restarted.handle(.retry(sessionGeneration: 2))
        #expect(restarted.state == live)
    }

    // MARK: remote

    @Test func whereARequestIsDueTheEstimateIsFollowedByTheRemotePhase() throws {
        var flow = estimating(remoteTag: "sonnet5.5")
        let input = try input(flow)
        let outcome = EstimateOutcome.estimate(estimate)
        #expect(flow.handle(.estimateFinished(outcome)) == [.startRemote(input, outcome)])
        #expect(flow.state == .estimating(input: input, phase: .remote(tag: "sonnet5.5")))

        // A refusal the table marks `yes` is followed by a request too, and one it marks `no` is not.
        var allowed = estimating(remoteTag: "sonnet5.5")
        let refusal = EstimateOutcome.refused(.noSurface, partial: nil)
        #expect(allowed.handle(.estimateFinished(refusal)) == [.startRemote(input, refusal)])
        var notAllowed = estimating(remoteTag: "sonnet5.5")
        #expect(notAllowed.handle(.estimateFinished(.refused(.noFood, partial: nil))).isEmpty)
        #expect(notAllowed.state == .refused(.reason(.noFood), heldTop: nil))

        // So is a failure, unless its photo cannot be read.
        var failed = estimating(remoteTag: "sonnet5.5")
        let failure = EstimateOutcome.failed(kind: "segmenter.failed", partial: estimate)
        #expect(failed.handle(.estimateFinished(failure)) == [.startRemote(input, failure)])
        #expect(failed.state == .estimating(input: input, phase: .remote(tag: "sonnet5.5")))
        var unreadable = estimating(remoteTag: "sonnet5.5")
        #expect(unreadable.handle(.estimateFinished(.failed(kind: "photo.unreadable", partial: nil))).isEmpty)
        #expect(unreadable.state == .refused(.error(kind: "photo.unreadable"), heldTop: nil))
    }

    @Test func theRemoteResultOpensTheReviewOrLeavesTheRefusalOrTheError() throws {
        var answered = estimating(remoteTag: "sonnet5.5")
        let input = try input(answered)
        _ = answered.handle(.estimateFinished(.estimate(estimate)))
        var draft = MealDraft(estimate: estimate, input: input)
        draft.corrections = [Correction(change: .portion(.half))]
        #expect(answered.handle(.remoteFinished(draft)).isEmpty)
        #expect(answered.state == .review(draft))

        var stands = estimating(remoteTag: "sonnet5.5")
        _ = stands.handle(.estimateFinished(.refused(.noVolume, partial: nil)))
        _ = stands.handle(.remoteFinished(nil))
        #expect(stands.state == .refused(.reason(.noVolume), heldTop: nil))

        // An error keeps its own kind.
        var error = estimating(remoteTag: "sonnet5.5")
        _ = error.handle(.estimateFinished(.failed(kind: "segmenter.timeout", partial: estimate)))
        _ = error.handle(.remoteFinished(nil))
        #expect(error.state == .refused(.error(kind: "segmenter.timeout"), heldTop: nil))

        // An answer to a refusal or a failure becomes the meal.
        for outcome in [EstimateOutcome.refused(.noVolume, partial: nil), .failed(kind: "segmenter.failed", partial: estimate)] {
            var made = estimating(remoteTag: "sonnet5.5")
            _ = made.handle(.estimateFinished(outcome))
            _ = made.handle(.remoteFinished(draft))
            #expect(made.state == .review(draft))
        }

        // A result that arrives in another state is dropped.
        var live = CaptureFlow(path: .oneView)
        _ = live.handle(.remoteFinished(draft))
        #expect(live.state == self.live)
    }

    // MARK: leaving

    @Test func closingOrLeavingTheForegroundWhileEstimatingAbandonsTheEstimate() {
        for event in [CaptureFlow.Event.closed, .leftForeground] {
            var awaitingPhoto = flow(.oneView, tap())
            #expect(awaitingPhoto.handle(event) == [.cancelEstimate])
            #expect(awaitingPhoto.state == live)

            var device = estimating()
            #expect(device.handle(event) == [.cancelEstimate])
            #expect(device.state == live)

            var remote = estimating(remoteTag: "sonnet5.5")
            _ = remote.handle(.estimateFinished(.estimate(estimate)))
            #expect(remote.handle(event) == [.cancelEstimate])
            #expect(remote.state == live)

            // A result that arrives afterwards is dropped.
            #expect(device.handle(.estimateFinished(.estimate(estimate))).isEmpty)
            #expect(device.state == live)
        }
    }

    @Test func leavingTheForegroundDropsAHeldTopDownPhotoAndKeepsARefusalAndAReview() {
        var holding = holding()
        #expect(holding.handle(.leftForeground).isEmpty)
        #expect(holding.state == live)

        var refused = estimating()
        _ = refused.handle(.estimateFinished(.refused(.noScale, partial: nil)))
        let refusal = refused.state
        _ = refused.handle(.leftForeground)
        #expect(refused.state == refusal)

        var review = estimating()
        _ = review.handle(.estimateFinished(.estimate(estimate)))
        let shown = review.state
        _ = review.handle(.leftForeground)
        #expect(review.state == shown)
    }

    @Test func theCameraStoppingDropsWhatNeedsItAndNothingElse() throws {
        // A held top-down photo, a photo being taken, and an estimate whose photo has not arrived.
        for before in [holding(), flow(.twoView, tap()), flow(.oneView, tap()), flow(.twoView, tap(), .photoTaken(top), tap())] {
            var flow = before
            #expect(flow.handle(.cameraStopped).isEmpty)
            #expect(flow.state == live)
            #expect(flow.path == before.path)
            // The photo that arrives afterwards is dropped.
            #expect(flow.handle(.photoTaken(top)).isEmpty)
            #expect(flow.state == live)
        }

        // An estimate that has its photo needs no camera, on the device or waiting for a remote answer.
        var remote = estimating(remoteTag: "sonnet5.5")
        _ = remote.handle(.estimateFinished(.estimate(estimate)))
        var refused = estimating()
        _ = refused.handle(.estimateFinished(.refused(.noScale, partial: nil)))
        var review = estimating()
        _ = review.handle(.estimateFinished(.estimate(estimate)))
        for before in [estimating(), remote, refused, refusedAtTheOblique(), review, flow(.oneView, .cameraDenied)] {
            var flow = before
            #expect(flow.handle(.cameraStopped).isEmpty)
            #expect(flow == before)
        }
    }

    // MARK: the refusal's actions

    private func refusedAtTheOblique() -> CaptureFlow {
        var flow = holding()
        _ = flow.handle(.trackingLost)
        _ = flow.handle(tap())
        _ = flow.handle(.photoTaken(oblique))
        return flow
    }

    @Test func retryKeepsTheTopDownOnlyForAnObliqueRefusalWhoseSessionGenerationIsCurrent() throws {
        var kept = refusedAtTheOblique()
        #expect(kept.handle(.retry(sessionGeneration: 1)).isEmpty)
        #expect(kept.state == .live(awaiting: .oblique, heldTop: top))
        // The pair is whole again: the next oblique photo is estimated.
        _ = kept.handle(tap())
        _ = kept.handle(.photoTaken(oblique))
        #expect(try input(kept).top == top)

        var restarted = refusedAtTheOblique()
        _ = restarted.handle(.retry(sessionGeneration: 2))
        #expect(restarted.state == live)

        // An estimate's refusal returns to the top-down photo, in 2-view too.
        var estimated = holding()
        _ = estimated.handle(tap())
        _ = estimated.handle(.photoTaken(oblique))
        _ = estimated.handle(.estimateFinished(.refused(.noCard, partial: nil)))
        _ = estimated.handle(.retry(sessionGeneration: 1))
        #expect(estimated.state == live)

        var failed = estimating()
        _ = failed.handle(.estimateFinished(.failed(kind: nil, partial: nil)))
        _ = failed.handle(.retry(sessionGeneration: 1))
        #expect(failed.state == live)
    }

    @Test func cancelReturnsToTheLiveCameraWithNothingKept() {
        var flow = refusedAtTheOblique()
        #expect(flow.handle(.cancel).isEmpty)
        #expect(flow.state == live)
    }

    @Test func useTwoViewSetsThePathFromA1ViewRefusal() {
        var flow = estimating()
        _ = flow.handle(.estimateFinished(.refused(.noScale, partial: nil)))
        #expect(flow.handle(.useTwoView).isEmpty)
        #expect(flow.path == .twoView)
        #expect(flow.state == live)

        // It is not offered in 2-view, and does nothing there.
        var twoView = refusedAtTheOblique()
        let refused = twoView.state
        _ = twoView.handle(.useTwoView)
        #expect(twoView.state == refused)
    }

    // MARK: the review's actions

    @Test func retakeDropsTheDraftAndDiscardAndRecordedCloseTheSurface() {
        var review = estimating()
        _ = review.handle(.estimateFinished(.estimate(estimate)))

        var retaken = review
        #expect(retaken.handle(.retake).isEmpty)
        #expect(retaken.state == live)

        for event in [CaptureFlow.Event.discard, .recorded] {
            var closed = review
            #expect(closed.handle(event) == [.closeSurface])
            #expect(closed.state == live)
            // Outside the review neither does anything.
            var live = CaptureFlow(path: .oneView)
            #expect(live.handle(event).isEmpty)
        }
    }

    // MARK: access and the path

    @Test func deniedShowsUntilAccessIsGranted() {
        var flow = CaptureFlow(path: .oneView)
        _ = flow.handle(.cameraDenied)
        #expect(flow.state == .denied)
        #expect(flow.handle(tap()).isEmpty)
        _ = flow.handle(.cameraGranted)
        #expect(flow.state == live)
    }

    @Test func choosingAPathWhileLiveStartsTheCaptureAgain() {
        var flow = holding()
        _ = flow.handle(.pathChosen(.oneView))
        #expect(flow.path == .oneView)
        #expect(flow.state == live)

        // Not while a capture is being estimated.
        var estimating = estimating()
        let before = estimating.state
        _ = estimating.handle(.pathChosen(.twoView))
        #expect(estimating.path == .oneView)
        #expect(estimating.state == before)
    }

    // MARK: status

    @Test func statusGivesOneStatusInThePriorityOfCaptureMd() {
        let holding = holding()
        let taking = flow(.twoView, tap())
        // Everything applies at once: the highest shows, then the next as each above it clears.
        #expect(taking.status(tracking: .initialising, chip: .tooFar, tilt: 0) == .initialising)
        #expect(taking.status(tracking: .lost, chip: .tooFar, tilt: 0) == .holdSteady)
        #expect(taking.status(tracking: .established, chip: .tooFar, tilt: 0) == .capturing)
        #expect(holding.status(tracking: .established, chip: .tooFar, tilt: 0) == .blocked(.tooFar))
        #expect(holding.status(tracking: .established, chip: nil, tilt: 0) == .target)
        #expect(holding.status(tracking: .established, chip: nil, tilt: 30) == nil)
        #expect(holding.status(tracking: .established, chip: nil, tilt: 30.1) == .target)
        // The top-down photo has no target status.
        #expect(CaptureFlow(path: .oneView).status(tracking: .established, chip: nil, tilt: 40) == nil)
        // Outside the live camera there is none.
        #expect(estimating().status(tracking: .lost, chip: .tooFar, tilt: 0) == nil)

        let texts: [CaptureFlow.Status] = [.initialising, .holdSteady, .capturing, .blocked(.noFood), .target]
        #expect(texts.map(\.text) == ["Initialising", "hold steady", "Capturing", "No food in view", "Target 25°"])
    }

    // MARK: property

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8] as [UInt64])
    func seededRandomEventsKeepTheFlowsPromises(seed: UInt64) {
        var random = SeededRandom(seed: seed)
        var flow = CaptureFlow(path: seed.isMultiple(of: 2) ? .oneView : .twoView)
        var photosSinceLive = 0
        // Whether the last tap that fired did so with an empty gate; no estimate starts otherwise.
        var lastFiredGateWasEmpty = false

        for _ in 0..<4000 {
            let event = randomEvent(&random)
            let before = flow
            let effects = flow.handle(event)

            if case .shutterTapped(let tap) = event {
                let failing = ShutterGate.failing(before.gate(tap.gate))
                let showsCamera = before.awaiting != nil
                let blocked = effects.filter { if case .logBlocked = $0 { true } else { false } }
                if showsCamera, let first = failing.first {
                    // Every blocked tap yields exactly one `logBlocked`, and changes nothing.
                    #expect(blocked == [.logBlocked(first)])
                    #expect(flow == before)
                } else {
                    #expect(blocked.isEmpty)
                }
                if effects.contains(where: { if case .logFired = $0 { true } else { false } }) {
                    lastFiredGateWasEmpty = failing.isEmpty
                    #expect(failing.isEmpty)
                }
            }

            // At most one `takePhoto` between `live` states.
            photosSinceLive += effects.filter { if case .takePhoto = $0 { true } else { false } }.count
            #expect(photosSinceLive <= 1)
            if case .live = flow.state { photosSinceLive = 0 }

            // No `startEstimate` while the gate fails.
            if effects.contains(where: { if case .startEstimate = $0 { true } else { false } }) {
                #expect(lastFiredGateWasEmpty)
            }

            // `closed` or `leftForeground` while estimating always ends live at the top-down photo with nothing held.
            if case .estimating = before.state, event == .closed || event == .leftForeground {
                #expect(effects == [.cancelEstimate])
                #expect(flow.state == live)
            }

            // `cameraStopped` leaves an estimate that has its photo as it was.
            if case .estimating(.some, _) = before.state, event == .cameraStopped {
                #expect(effects.isEmpty)
                #expect(flow == before)
            }
        }
    }

    private func randomEvent(_ random: inout SeededRandom) -> CaptureFlow.Event {
        switch Int.random(in: 0..<21, using: &random) {
        case 0...5:
            // Half the taps meet a failing gate.
            let fails = Int.random(in: 0..<4, using: &random)
            return tap({
                if fails == 0 { $0.distance = 100 }
                if fails == 1 { $0.trackingEstablished = false }
            }, attempt: UUID(uuid: (UInt8.random(in: 0...255, using: &random), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)))
        case 6...8:
            let role: PhotoRole = Bool.random(using: &random) ? .topDown : .oblique
            let tilt = [0.0, 25, 70][Int.random(in: 0..<3, using: &random)]
            return .photoTaken(Self.frame(role, tilt: tilt, generation: Int.random(in: 1...2, using: &random)))
        case 9: return .trackingLost
        case 10: return .stageStarted(Stage.allCases[Int.random(in: 0..<Stage.allCases.count, using: &random)])
        case 11...12:
            let outcomes: [EstimateOutcome] = [.estimate(estimate), .refused(.noScale, partial: nil), .refused(.noFood, partial: nil), .failed(kind: nil, partial: nil), .failed(kind: nil, partial: estimate)]
            return .estimateFinished(outcomes[Int.random(in: 0..<outcomes.count, using: &random)])
        case 13: return .remoteFinished(nil)
        case 14: return .closed
        case 15: return .leftForeground
        case 16: return .retry(sessionGeneration: Int.random(in: 1...2, using: &random))
        case 17: return [.cancel, .useTwoView, .retake][Int.random(in: 0..<3, using: &random)]
        case 18: return [.discard, .recorded, .photoFailed(kind: nil)][Int.random(in: 0..<3, using: &random)]
        case 19: return .cameraStopped
        default: return .pathChosen(Bool.random(using: &random) ? .oneView : .twoView)
        }
    }
}
