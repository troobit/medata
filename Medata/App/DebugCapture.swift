#if DEBUG
import Estimation
import Foundation
import Navigation
import Platform
import Training
import UIKit

/// What a Debug build's capture page works through when `MEDATA_CAPTURE` is set, so the UI tests
/// can meet each state of the page on the fixed frame. The models are still the build's own, which
/// are the stubs only under `MODEL_STUB`. The value is a comma-separated list of options:
/// `denied` (camera access is denied), `close` (the food is 20 cm away), `tilted` (the camera is
/// 10° from straight down), `card` (an ID-1 card lies by the plate), `no-depth` (the phone has no
/// depth sensor), `no-models` (the build has no models), `slow` (the estimate takes three seconds longer),
/// `refuse-<reason>` (the volume step refuses with that `RefusalReason`), `fail` (the estimate
/// throws an error that names no kind), `fail-memory` (one whose kind is `out of memory`), `unknown`
/// (the disc is `Unknown food`) and `plate` (four foods, one a liquid and one unknown, beside an
/// unsupported liquid, each food measured at a fixed volume). For remote estimation: `remote-on`
/// (the switch is on and a key is stored for the default model's provider), `remote-first` (the
/// estimate order places that model's whole answer above every method) and what the provider does,
/// which is to answer unless it is `remote-refuse`, `remote-invalid`, `remote-fail` or `remote-late`.
/// Keys are kept in memory, and nothing is sent to a provider.
/// `stored`, on a phone, leaves everything as the app has it, the camera included, but for the frames:
/// each has the top-down photo, depth, lens and pose of `Documents/capture.medatabundle` (training design, Trial copy).
/// Beside it, `no-camera` gives those frames with no camera, and `shoot=<n>` has the app take n estimates by itself.
/// Anything else, as `1`, asks for the fixed frame as it is.
nonisolated struct DebugCapture {
    private let options: Set<String>

    /// Nil unless the launch asked for it.
    init?() {
        guard let value = ProcessInfo.processInfo.environment["MEDATA_CAPTURE"] else { return nil }
        options = Set(value.split(separator: ",").map(String.init))
    }

    /// Kept for the life of the process, so a test leaves nothing in the Keychain.
    @MainActor
    var credentials: any CredentialStore {
        let credentials = DebugSources.MemoryCredentials()
        if options.contains("remote-on") {
            UserDefaults.standard.set(true, forKey: RemoteDefaults.isOn)
            try? credentials.set("a key", for: .remoteAnthropic)
        }
        return credentials
    }

    @MainActor
    private var order: EstimateOrder {
        guard options.contains("remote-first"), let model = AppModels.remote.models.selected(nil) else { return AppModels.estimateOrder }
        let entries = [OrderEntry.remote(model.modelIdentifier, way: .whole)] + PathOrder.default.entries
        return EstimateOrder(version: "remote-first", paths: Dictionary(uniqueKeysWithValues: CapturePath.allCases.map { ($0, PathOrder(entries: entries)) }))
    }

    /// The frame of the capture copied to the app; nothing where `stored` is not asked for or the capture cannot be read.
    var stored: CameraFrame? {
        guard options.contains("stored"),
              let frame = try? CaptureBundle(contentsOf: .documentsDirectory.appending(path: "capture.medatabundle")).input.top,
              let image = try? PhotoDecoder.decode(frame.photo).image()
        else { return nil }
        return CameraFrame(frame: frame, pixels: .image(image), tracking: true)
    }

    var hasNoCamera: Bool { options.contains("no-camera") }

    /// Where `shoot=<n>` is asked for, opens the capture page, does what a tap on the shutter does once it is
    /// enabled, discards the result once its bundle is written, n times, and ends the app. What happens is
    /// printed a line at a time, for `devicectl` to show on the Mac.
    @MainActor
    func shootIfAsked(_ capture: CaptureModel, _ entries: EstimationLogStore, _ router: AppRouter) {
        guard let count = options.lazy.compactMap({ $0.hasPrefix("shoot=") ? Int($0.dropFirst(6)) : nil }).first else { return }
        Task {
            Self.say("process \(getpid())")
            for number in 1...count {
                router.open(.capture)
                let isReady = await Self.wait {
                    // A system alert that nobody answers leaves the app inactive, which only the camera has to stop for.
                    if hasNoCamera, capture.cameraState == .stopped { capture.sceneActive(true) }
                    return capture.shutterEnabled
                }
                guard isReady else {
                    let app = ["active", "inactive", "in the background"][UIApplication.shared.applicationState.rawValue]
                    Self.say("no shutter: app \(app), page \(router.surfaces.contains(.capture) ? "open" : "not open"), camera access \(capture.services.camera.state()), camera \(capture.cameraState), \(capture.status?.text ?? "no status")")
                    _exit(1)
                }
                Self.say("estimate \(number): \(LeastMemory.available() / 1_000_000) MB left before it")
                capture.shutterTapped()
                var step = ""
                while capture.flow.busy {
                    if case .estimating(_, let phase) = capture.flow.state, phase.stepText != step {
                        step = phase.stepText
                        Self.say(step)
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                let entry = capture.logEntry
                Self.say("\(entry?.result.rawValue ?? "no result") \(entry?.error ?? entry?.refusal?.rawValue ?? entry?.carbohydrate.map { "\($0) g" } ?? "")")
                if let entry { _ = await Self.wait { (try? entries.entry(entry.attempt)?.bundle).map { $0 != .pending } ?? false } }
                if case .review = capture.flow.state { capture.send(.discard) } else { capture.close() }
                _ = await Self.wait { !router.surfaces.contains(.capture) }
            }
            _exit(0)
        }
    }

    /// Whether it came to be so within a minute.
    @MainActor
    private static func wait(until isSo: () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if isSo() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data("\(line)\n".utf8))
    }

    @MainActor
    func services(developerMode: DeveloperMode) -> CaptureServices {
        let (distance, tilt): (Double, Double) = (options.contains("close") ? 200 : 350, options.contains("tilted") ? 10 : 0)
        let step = Volume(
            refusal: options.lazy.compactMap { $0.hasPrefix("refuse-") ? RefusalReason(rawValue: String($0.dropFirst(7))) : nil }.first,
            failure: options.contains("fail-memory") ? .named : options.contains("fail") ? .unnamed : nil,
            slow: options.contains("slow"), fixed: options.contains("plate")
        )
        let scene: Scene? = options.contains("plate") ? .plate : options.contains("unknown") ? .unknown : nil
        let models: (any ModelProvider)? = AppModels.provider.map { provider in scene.map { Models(scene: $0, standard: provider) } ?? provider }
        let order = order
        var services = CaptureServices(
            models: options.contains("no-models") ? nil : models, foodDatabase: AppModels.foodDatabase, order: order,
            developerMode: developerMode, remote: AppModels.remote, volume: { step.over(StandardVolume(models: $0, order: order, wait: $1)) },
            makeSource: { [options] in
                FixedFrameSource(distance: distance, tilt: tilt, card: options.contains("card"), hasDepthSensor: !options.contains("no-depth"))
            }
        )
        services.camera = .fixed(!options.contains("denied"))
        services.remoteClient = { [options] _, _ in Remote(options: options) }
        return services
    }

    /// A provider that answers after two seconds: `Basmati rice`, 100 g with 30 g of carbohydrate, for
    /// each food sent, and `Naan`, 50 g with 25 g, beside them. Each request adds a line to
    /// `remote-sent` in the data directory.
    struct Remote: RemoteEstimating {
        let options: Set<String>

        func send(_ request: RemoteRequest, to model: RemoteModel) async -> RemoteReply {
            Self.count()
            try? await Task.sleep(for: .seconds(options.contains("remote-late") ? 30 : 2))
            if options.contains("remote-refuse") { return RemoteReply(outcome: .refused, reason: "Your credit balance is too low.") }
            if options.contains("remote-fail") { return RemoteReply(outcome: .networkError) }
            let foods = request.foods.map {
                #"{"number":\#($0.number),"name":"Basmati rice","closest":"white_rice","grams":100,"carbohydrate":30}"#
            }.joined(separator: ",")
            let naan = #"{"name":"Naan","closest":null,"grams":50,"carbohydrate":25,"outline":[{"x":0.1,"y":0.1},{"x":0.3,"y":0.1},{"x":0.3,"y":0.2}]}"#
            let body = options.contains("remote-invalid") ? "{}" : #"{"foods":[\#(foods)],"added":[\#(naan)]}"#
            return RemoteReply(outcome: .answered, body: body, reportedModel: model.modelIdentifier, inputTokens: 1800, outputTokens: 240)
        }

        private static func count() {
            guard let directory = ProcessInfo.processInfo.environment["MEDATA_DIRECTORY"] else { return }
            let file = URL(filePath: directory).appending(path: "remote-sent")
            let sent = (try? Data(contentsOf: file)) ?? Data()
            try? (sent + Data("sent\n".utf8)).write(to: file)
        }
    }

    /// What the segmenter is made to see in place of the disc of rice.
    enum Scene {
        case unknown, plate
    }

    /// The build's models with a segmenter that sees a scene.
    struct Models: ModelProvider {
        let scene: Scene
        let standard: any ModelProvider

        func segmenter() throws -> any SegmenterModel { Segmenter(scene: scene, inputSide: try standard.segmenter().inputSide) }
        func depthCompletion() throws -> (any DepthCompletionModel)? { try standard.depthCompletion() }
        func reconstruction() throws -> (any ReconstructionModel)? { try standard.reconstruction() }
    }

    struct Segmenter: SegmenterModel {
        let scene: Scene
        let identity = ModelIdentity(source: .stub, version: "stub")
        let foodListVersion = FoodList.version
        let inputSide: Int

        /// Each disc as its centre and radius, in shares of the width, with its class.
        private var discs: [(x: Double, y: Double, radius: Double, index: Int)] {
            switch scene {
            case .unknown:
                [(0, 0, 0.2, FoodList.unknownFood)]
            case .plate:
                [
                    (-0.13, -0.13, 0.09, food("white_rice")), (0.13, -0.13, 0.09, food("chicken")), (-0.13, 0.13, 0.09, food("milk")),
                    (0.13, 0.13, 0.09, FoodList.unknownFood),
                    (-0.38, 0, 0.05, FoodList.unsupportedLiquid),
                ]
            }
        }

        private func food(_ key: String) -> Int { FoodList.index(of: key) ?? FoodList.unknownFood }

        func scores(for input: LetterboxedImage) async throws -> ClassScores {
            let size = input.content
            let (width, height) = (Double(size.width), Double(size.height))
            var scores = [Float16](repeating: 0, count: FoodList.classCount * size.count)
            for y in 0..<size.height {
                for x in 0..<size.width {
                    let (dx, dy) = ((Double(x) + 0.5 - width / 2) / width, (Double(y) + 0.5 - height / 2) / width)
                    let disc = discs.first { ((dx - $0.x) * (dx - $0.x) + (dy - $0.y) * (dy - $0.y)).squareRoot() <= $0.radius }
                    scores[(disc?.index ?? FoodList.background) * size.count + y * size.width + x] = 10
                }
            }
            return ClassScores(classes: FoodList.classCount, size: size, photo: input.photo, scores: scores)
        }
    }

    /// The standard volume step, made to refuse, fail, take longer or give fixed volumes.
    struct Volume: VolumeMeasuring {
        enum Failure {
            case named, unnamed
        }

        struct OutOfMemory: EstimateError {
            let kind = "out of memory"
        }

        struct Unnamed: Error {}

        var refusal: RefusalReason?
        var failure: Failure?
        var slow = false
        /// Every food is measured by `depth` at 60 cm³ and 20 more for each number, on a flat resting surface.
        var fixed = false
        private var standard: (any VolumeMeasuring)?

        init(refusal: RefusalReason? = nil, failure: Failure? = nil, slow: Bool = false, fixed: Bool = false) {
            self.fixed = fixed
            self.refusal = refusal
            self.failure = failure
            self.slow = slow
        }

        func over(_ standard: any VolumeMeasuring) -> Volume {
            var step = self
            step.standard = standard
            return step
        }

        func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
            if slow { try? await Task.sleep(for: .seconds(3)) }
            switch failure {
            case .named: throw OutOfMemory()
            case .unnamed: throw Unnamed()
            case nil: break
            }
            return try await standard?.prepare(request) ?? VolumeModelOutput()
        }

        func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
            var result = standard?.measure(request, models) ?? VolumeResult(methods: [], chosen: nil, order: .default, refusal: .noSurface)
            if fixed {
                let volumes = Dictionary(uniqueKeysWithValues: request.foods.map { ($0.number, 60 + 20 * Double($0.number)) })
                result.methods = [MethodVolumes(method: .depth, volumes: volumes, mayBeChosen: true)]
                result.chosen = .depth
                result.refusal = nil
                result.surface = SurfaceFacts(kind: .resting, source: "depth", residual: 1)
                result.depthCoverage = 1
                result.foodNotes = Dictionary(uniqueKeysWithValues: request.foods.filter { $0.kind == .liquid }.map { ($0.number, .liquidMeasured) })
            }
            if let refusal {
                result.refusal = refusal
                result.chosen = nil
            }
            return result
        }
    }
}
#endif
