import CoreGraphics
import Estimation
import Foundation
import Platform

/// What the live view shows and the shutter gate reads, at most ten times a second.
nonisolated struct LiveReading: Sendable, Equatable {
    /// In degrees from straight down.
    var tilt: Double
    /// From the awaited photo's target, in the screen's axes.
    var deviation: Tilt.Deviation
    /// To the food, in millimetres.
    var distance: Double?
    var tracking: Bool
    var foodSeenAt: Date?
    var cardSeenAt: Date?
    /// The live segmenter's last run threw (Q67).
    var segmenterFailed: Bool
    var sessionGeneration: Int
}

/// The work on each live frame that is not the camera's own, off the main actor (14.1): the
/// distance to the food, the live segmenter's and the card detector's runs, and the blanking and
/// encoding of the frame taken as a photo.
actor LiveReader {
    nonisolated struct NoFrame: EstimateError {
        let kind = "no camera frame"
    }

    /// Finds the card in a frame's image.
    typealias CardFinder = @Sendable (CGImage) -> CardCorners?

    private let segmenter: (any SegmenterModel)?
    private let findCard: CardFinder
    private let log: Log
    private var newest: CameraFrame?
    private var food: LiveFood?
    private var foodSeenAt: Date?
    private var cardSeenAt: Date?
    private var segmenterFailed = false
    private var runs = LiveRuns()
    private var cardRuns = LiveRuns()
    private var telemetry = Throttle(interval: Telemetry.interval)
    /// The top-down photo of the 2-view capture in progress, as it was encoded, and the card found in it.
    private var top: (frame: CapturedFrame, card: CardCorners?)?

    init(segmenter: (any SegmenterModel)?, findCard: @escaping CardFinder = CardDetector.detect, log: Log = Log(category: "Capture")) {
        self.segmenter = segmenter
        self.findCard = findCard
        self.log = log
    }

    /// Takes a frame as the newest, and gives a reading where one is due. The live segmenter runs
    /// only while `wantsFood`: while the flow is `live`. The card detector runs only while
    /// `wantsCard`: on a phone with no depth sensor, in 2-view, while the top-down photo is awaited (2.1).
    /// `target` is the awaited photo's tilt, in degrees.
    func ingest(_ camera: CameraFrame, wantsFood: Bool, wantsCard: Bool, target: Double) -> LiveReading? {
        let frame = camera.frame
        // A frame of another start: what was seen before it is not of this view.
        if let newest, newest.frame.sessionGeneration != frame.sessionGeneration { forget() }
        newest = camera
        if wantsFood, let segmenter, runs.start(at: frame.takenAt) {
            Task { await segment(camera, with: segmenter) }
        }
        if wantsCard, cardRuns.start(at: frame.takenAt) {
            Task { await lookForCard(in: camera) }
        }
        guard telemetry.pass(at: frame.takenAt) else { return nil }
        return LiveReading(
            tilt: Tilt.degrees(frame.pose),
            deviation: Tilt.deviation(frame.pose, target: target, orientation: frame.displayOrientation),
            distance: FoodDistance.measure(food: food, depth: frame.depth, lens: frame.lens, pose: frame.pose, planeHeight: camera.planeHeight),
            tracking: camera.tracking, foodSeenAt: foodSeenAt, cardSeenAt: cardSeenAt, segmenterFailed: segmenterFailed,
            sessionGeneration: frame.sessionGeneration
        )
    }

    /// The newest frame as a photo: encoded once, as HEIC, after any card is blanked (4.16). In
    /// 2-view the detector runs on the frame taken; the corners it finds in the top-down frame are
    /// given back with that photo. In 1-view no detector runs.
    func photo(_ role: PhotoRole, twoView: Bool) async throws -> (frame: CapturedFrame, card: CardCorners?) {
        guard let newest else { throw NoFrame() }
        guard twoView else { return try await Self.encode(newest, as: role) { _, _ in ([], nil) } }
        let findCard = findCard
        switch role {
        case .topDown:
            let photo = try await Self.encode(newest, as: role) { image, _ in
                let card = findCard(image)
                return (CardBlanking.areas(topDown: card), card)
            }
            top = photo
            return photo
        case .oblique:
            let top = top
            return try await Self.encode(newest, as: role) { image, oblique in
                guard let top else { return (CardBlanking.areas(topDown: findCard(image)), nil) }
                return (CardBlanking.areas(oblique: oblique, top: top.frame, card: top.card, found: findCard(image)), nil)
            }
        }
    }

    /// The source paused: nothing seen before the pause is a photo or food in view after it.
    func forget() {
        newest = nil
        food = nil
        foodSeenAt = nil
        cardSeenAt = nil
        segmenterFailed = false
        top = nil
    }

    private func lookForCard(in camera: CameraFrame) async {
        let found = await Self.card(in: camera, with: findCard)
        cardRuns.finish()
        guard newest?.frame.sessionGeneration == camera.frame.sessionGeneration else { return }
        // Seen when the run that found it ends, as food is.
        if found != nil { cardSeenAt = newest?.frame.takenAt }
        log.debug("live.card", .flag(found != nil))
    }

    @concurrent private static func card(in camera: CameraFrame, with findCard: CardFinder) async -> CardCorners? {
        camera.image().flatMap(findCard)
    }

    private func segment(_ camera: CameraFrame, with segmenter: any SegmenterModel) async {
        var found: LiveFood?
        var failed = false
        do { found = try await Self.food(in: camera, with: segmenter) } catch { failed = true }
        runs.finish()
        // A run that ends after a pause or a restart says nothing of the view now.
        guard newest?.frame.sessionGeneration == camera.frame.sessionGeneration else { return }
        food = found
        segmenterFailed = failed
        // Food is seen when the run that found it ends, so a segmenter slower than the live rate
        // still holds the shutter open between its runs (2.1).
        if let found, found.hasFood { foodSeenAt = newest?.frame.takenAt }
        log.debug("live.segmented", .flag(found?.hasFood ?? false))
    }

    /// Nothing for a frame that cannot be read. Throws only what the segmenter throws.
    @concurrent private static func food(in camera: CameraFrame, with segmenter: any SegmenterModel) async throws -> LiveFood? {
        guard let image = camera.image(), let photo = try? PhotoDecoder.decode(image) else { return nil }
        let scores = try await segmenter.scores(for: Letterbox.make(photo, side: segmenter.inputSide))
        return LiveFood(scores: scores, at: camera.frame.takenAt)
    }

    /// `blanking` gives what is filled with grey before the one encoding, and the card to hand back.
    @concurrent private static func encode(
        _ camera: CameraFrame, as role: PhotoRole, blanking: @Sendable (CGImage, CapturedFrame) -> (areas: [CardCorners], card: CardCorners?)
    ) async throws -> (frame: CapturedFrame, card: CardCorners?) {
        guard let image = camera.image() else { throw NoFrame() }
        var frame = camera.frame
        frame.role = role
        let (areas, card) = blanking(image, frame)
        frame.photo = try PhotoEncoder.heic(try CardBlanking.blank(image, areas), orientation: frame.displayOrientation)
        return (frame, card)
    }
}
