#if DEBUG
import CoreGraphics
import Estimation
import Foundation
import Platform
import simd
import UIKit

/// The camera on the simulator, which has no AR camera: one stored frame of a plate, with depth, its
/// position tracked from the first moment and the food 35 cm away, so the app's tests can take a
/// photo (estimation tasks, task 16). Each photo is taken at its role's tilt. After a top-down photo
/// the phone is held for the oblique, and after an oblique photo or a restart it is over the plate again.
///
/// `MEDATA_CAPTURE` changes it for a UI test, as a comma-separated list: `denied` (camera access is
/// denied), `distance=<mm>` (the food's distance), `tilt=<degrees>` (the top-down tilt), `nodepth`
/// (a phone with no depth sensor), `card` (a card lies by the plate, which the detector finds at
/// `card`'s corners) and `lose` (position tracking is lost once, just after the first top-down photo).
final class FixedFrameSource: FrameSource {
    struct Options: Equatable {
        var access: PermissionState = .granted
        var distance: Double = 350
        var topTilt: Double = 0
        var hasDepthSensor = true
        var hasCard = false
        var losesTracking = false

        init(
            access: PermissionState = .granted, distance: Double = 350, topTilt: Double = 0, hasDepthSensor: Bool = true,
            hasCard: Bool = false, losesTracking: Bool = false
        ) {
            self.access = access
            self.distance = distance
            self.topTilt = topTilt
            self.hasDepthSensor = hasDepthSensor
            self.hasCard = hasCard
            self.losesTracking = losesTracking
        }

        init(_ text: String) {
            for option in text.split(separator: ",") {
                let parts = option.split(separator: "=", maxSplits: 1).map(String.init)
                switch (parts.first, parts.count == 2 ? Double(parts[1]) : nil) {
                case ("denied", _): access = .denied
                case ("nodepth", _): hasDepthSensor = false
                case ("card", _): hasCard = true
                case ("lose", _): losesTracking = true
                case ("distance", let value?): distance = value
                case ("tilt", let value?): topTilt = value
                default: break
                }
            }
        }
    }

    static let size = PixelSize(width: 640, height: 480)
    static let lens = LensParameters(fx: 500, fy: 500, cx: 320, cy: 240, size: size)
    static let depthSize = PixelSize(width: 256, height: 192)
    /// Where the card lies with `card`: 122 by 77 pixels, an ID-1 card's shape, in the corner clear of the plate.
    static let card = CardCorners(
        topLeft: PixelPoint(x: 16, y: 16), topRight: PixelPoint(x: 138, y: 16), bottomRight: PixelPoint(x: 138, y: 93),
        bottomLeft: PixelPoint(x: 16, y: 93)
    )

    let options: Options
    var hasDepthSensor: Bool { options.hasDepthSensor }
    private(set) var generation = 0
    private(set) var isRunning = false
    /// Whether the torch is lit, for the tests.
    private(set) var torchOn = false
    var onReadings: ((LiveReadings) -> Void)?
    /// The stored frame always shows food; there is no segmenter to run.
    var segmentsLive = true
    /// While on, the readings have the card seen now, where there is one.
    var detectsCards = false
    /// The stored frame, as the preview shows it and before any card is blanked.
    let image: CGImage?
    /// The photo the phone is held for.
    private var aim: PhotoRole = .topDown
    private var publishing: Task<Void, Never>?
    /// With `lose`: whether tracking has been lost.
    private var lost = false
    /// The depth, made once from the stub reconstruction's dome so the stub models measure the plate.
    private let depth = Task { await FixedFrameSource.makeDepth() }

    init(options: Options = Options()) {
        self.options = options
        image = Self.makeImage(card: options.hasCard)
    }

    /// The source a launch asks for with `MEDATA_CAPTURE`; `depthSensorOff` makes it a phone with no
    /// depth sensor, as `Depth sensor off` does to the AR session (13.11).
    static func fromEnvironment(depthSensorOff: Bool) -> FixedFrameSource {
        var options = Options(ProcessInfo.processInfo.environment["MEDATA_CAPTURE"] ?? "")
        if depthSensorOff {
            options.hasDepthSensor = false
        }
        return FixedFrameSource(options: options)
    }

    func requestAccess() async -> PermissionState {
        options.access
    }

    func start() {
        generation += 1
        isRunning = true
        aim = .topDown
        publish()
        publishing?.cancel()
        publishing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(LiveRate.telemetry))
                guard !Task.isCancelled else { return }
                self?.publish()
            }
        }
    }

    func pause() {
        isRunning = false
        publishing?.cancel()
        publishing = nil
    }

    func setTorch(_ on: Bool) {
        torchOn = on
    }

    /// The stored frame, its card blanked and encoded once as a PNG, which the photo decoder reads as
    /// it does a HEIC.
    func takePhoto(_ role: PhotoRole, findsCard: Bool, top: HeldTop?) async throws -> TakenPhoto {
        let depth = hasDepthSensor ? await depth.value : nil
        guard isRunning else { throw PhotoError.noFrame }
        let pose = pose(for: role)
        let card = findsCard && options.hasCard ? Self.card : nil
        let areas = CardBlanking.areas(found: card, lens: Self.lens, pose: pose, top: top)
        guard let image, let photo = CardBlanking.encode(image, areas: areas, type: "public.png") else { throw PhotoError.notEncoded }
        let frame = CapturedFrame(
            role: role, takenAt: .now, photo: photo, size: Self.size, lens: Self.lens, pose: pose, depth: depth,
            sessionGeneration: generation, displayOrientation: .right
        )
        aim = role == .topDown ? .oblique : .topDown
        if role == .topDown, options.losesTracking, !lost {
            lost = true
            // Reported in a task of its own, which runs once the page holds the photo.
            Task { [weak self] in self?.loseTracking() }
        }
        return TakenPhoto(frame: frame, card: card)
    }

    /// Reports position tracking lost in one set of readings; the next reports it normal again.
    func loseTracking() {
        publish(tracking: .lost)
    }

    private func publish(tracking: Tracking = .normal) {
        guard isRunning else { return }
        let now = Date.now
        onReadings?(LiveReadings(
            tracking: tracking, distance: options.distance, tilt: Tilt.degrees(pose(for: aim)), foodSeenAt: now,
            cardSeenAt: detectsCards && options.hasCard ? now : nil, at: now, hasDepthSensor: hasDepthSensor, obliqueTiltUnlocked: false
        ))
    }

    /// Looking down from 350 mm, turned about the camera's +x axis by the aimed photo's tilt.
    private func pose(for role: PhotoRole) -> CameraPose {
        let tilt = role == .topDown ? options.topTilt : Tilt.target(for: .oblique)
        let downward = simd_double3x3(columns: ([1, 0, 0], [0, 0, 1], [0, -1, 0]))
        let turn = simd_double3x3(simd_quatd(angle: tilt * .pi / 180, axis: [1, 0, 0]))
        return CameraPose(worldFromCamera: RigidTransform(rotation: downward * turn, translation: [0, 350, 0]))
    }

    private static func makeDepth() async -> DepthMap? {
        let lens = lens.scaled(to: depthSize)
        guard let dome = try? await StubReconstruction().reconstruct(photo: Data(), lens: lens).depth else { return nil }
        return DepthMap(
            size: depthSize, lens: lens, millimetres: Array(dome.millimetres),
            confidence: [UInt8](repeating: DepthMap.highestConfidence, count: depthSize.count)
        )
    }

    /// A plate on a table and, with `card`, a white card printed with dark bands. The bands stop short
    /// of the card's edges: a band across its whole width breaks its outline, and Vision then finds no card.
    private static func makeImage(card: Bool) -> CGImage? {
        let (width, height) = (size.width, size.height)
        var rgb = [UInt8](repeating: 0, count: size.count * 4)
        for y in 0..<height {
            for x in 0..<width {
                let distance = ((Double(x) - 320) * (Double(x) - 320) + (Double(y) - 240) * (Double(y) - 240)).squareRoot()
                var colour: (UInt8, UInt8, UInt8) = distance < 128 ? (214, 196, 150) : distance < 190 ? (236, 236, 232) : (92, 70, 54)
                if card, (16..<138).contains(x), (16..<93).contains(y) {
                    let printed = ((30..<44).contains(y) && (26..<128).contains(x)) || ((60..<84).contains(y) && (28..<70).contains(x))
                    colour = printed ? (40, 60, 120) : (246, 246, 246)
                }
                let index = (y * width + x) * 4
                (rgb[index], rgb[index + 1], rgb[index + 2], rgb[index + 3]) = (colour.0, colour.1, colour.2, 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(rgb) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}
#endif
