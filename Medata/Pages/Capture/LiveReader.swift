import CoreGraphics
import Estimation
import Foundation
import Platform

/// What the live view shows and the shutter gate reads, at most ten times a second.
nonisolated struct LiveReading: Sendable, Equatable {
    /// In degrees from straight down.
    var tilt: Double
    /// To the food, in millimetres.
    var distance: Double?
    var tracking: Bool
    var foodSeenAt: Date?
    var sessionGeneration: Int
}

/// The work on each live frame that is not the camera's own, off the main actor (14.1): the
/// distance to the food, the live segmenter's runs, and the encoding of the frame taken as a photo.
actor LiveReader {
    nonisolated struct NoFrame: EstimateError {
        let kind = "no camera frame"
    }

    private let segmenter: (any SegmenterModel)?
    private let log: Log
    private var newest: CameraFrame?
    private var food: LiveFood?
    private var foodSeenAt: Date?
    private var runs = LiveRuns()
    private var telemetry = Throttle(interval: Telemetry.interval)

    init(segmenter: (any SegmenterModel)?, log: Log = Log(category: "Capture")) {
        self.segmenter = segmenter
        self.log = log
    }

    /// Takes a frame as the newest, and gives a reading where one is due.
    func ingest(_ camera: CameraFrame) -> LiveReading? {
        let frame = camera.frame
        // A frame of another start: what was seen before it is not of this view.
        if let newest, newest.frame.sessionGeneration != frame.sessionGeneration { forget() }
        newest = camera
        if let segmenter, runs.start(at: frame.takenAt) {
            Task { await segment(camera, with: segmenter) }
        }
        guard telemetry.pass(at: frame.takenAt) else { return nil }
        return LiveReading(
            tilt: Tilt.degrees(frame.pose),
            distance: FoodDistance.measure(food: food, depth: frame.depth, lens: frame.lens, pose: frame.pose, planeHeight: camera.planeHeight),
            tracking: camera.tracking, foodSeenAt: foodSeenAt, sessionGeneration: frame.sessionGeneration
        )
    }

    /// The newest frame as a photo: encoded once, as HEIC.
    func photo(_ role: PhotoRole) async throws -> CapturedFrame {
        guard let newest else { throw NoFrame() }
        return try await Self.encode(newest, as: role)
    }

    /// The source paused: nothing seen before the pause is a photo or food in view after it.
    func forget() {
        newest = nil
        food = nil
        foodSeenAt = nil
    }

    private func segment(_ camera: CameraFrame, with segmenter: any SegmenterModel) async {
        let found = await Self.food(in: camera, with: segmenter)
        runs.finish()
        // A run that ends after a pause or a restart says nothing of the view now.
        guard newest?.frame.sessionGeneration == camera.frame.sessionGeneration else { return }
        food = found
        // Food is seen when the run that found it ends, so a segmenter slower than the live rate
        // still holds the shutter open between its runs (2.1).
        if let found, found.hasFood { foodSeenAt = newest?.frame.takenAt }
        log.debug("live.segmented", .flag(found?.hasFood ?? false))
    }

    @concurrent private static func food(in camera: CameraFrame, with segmenter: any SegmenterModel) async -> LiveFood? {
        guard let image = camera.image(), let photo = try? PhotoDecoder.decode(image),
              let scores = try? await segmenter.scores(for: Letterbox.make(photo, side: segmenter.inputSide))
        else { return nil }
        return LiveFood(scores: scores, at: camera.frame.takenAt)
    }

    @concurrent private static func encode(_ camera: CameraFrame, as role: PhotoRole) async throws -> CapturedFrame {
        guard let image = camera.image() else { throw NoFrame() }
        var frame = camera.frame
        frame.role = role
        frame.photo = try PhotoEncoder.heic(image, orientation: frame.displayOrientation)
        return frame
    }
}
