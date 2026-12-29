import Foundation
import Platform

/// What every method reads for one capture: the request, the shape models' recorded outputs, and
/// what is worked out once for all of them.
public struct MethodCapture: Sendable {
    public var request: VolumeRequest
    public var depthUsable: Bool
    /// At the model's own scale; nothing in a build with no reconstruction model.
    public var reconstruction: Reconstruction?
    /// The reliability at or above which the reconstruction's own scale may be chosen (4.14).
    public var scaleThreshold: Double?
    /// The completed surface, where depth is usable; nothing in a build with no depth-completion model (4.20).
    public var completion: DepthImage?
    public var surface: RestingSurface
    /// The reconstruction's plane at the surface pixels, fitted once at its own scale.
    public var reconstructionPlane: Plane?
    /// The `scaled` factor (4.12): the median, over food pixels with a depth reading, of depth's
    /// distance divided by the reconstruction's.
    public var scaledFactor: Double?
    /// The `card` factor: the median, over the pixels inside the card, of the card plane's depth
    /// divided by the reconstruction's. Nothing in 1-view, or where no card passes `CardPose`.
    public var cardFactor: Double?
    /// The `stereo` factor: the median, over the points placed from two photos, of the point's
    /// depth divided by the reconstruction's. Nothing in 1-view, or with fewer than 20 points.
    public var stereoFactor: Double?
}

/// A method for one capture: a depth image of the top-down photo, the factor that multiplies it
/// about the lens, and the resting surface as that scaled image shows it.
public struct MethodSurface: Sendable {
    public var depth: DepthImage
    public var scale: Double
    public var plane: Plane
    public var mayBeChosen: Bool

    public init(depth: DepthImage, scale: Double, plane: Plane, mayBeChosen: Bool) {
        self.depth = depth
        self.scale = scale
        self.plane = plane
        self.mayBeChosen = mayBeChosen
    }
}

/// One row of the method table. A new method (4.23) is one more row and nothing else.
public protocol VolumeMethod: Sendable {
    var name: MethodName { get }
    /// Nothing where the capture does not allow the method, which is then not worked out.
    func surface(in capture: MethodCapture) -> MethodSurface?
}

/// A model that failed or ran too long. The segmenter's ends the estimate, and `kind` names it for
/// the log and the refusal (7.2); an estimate goes on without a shape model (7.7).
public struct ShapeModelError: EstimateError, Equatable {
    public enum Cause: String, Sendable {
        case failed, timeout
    }

    public var role: ModelRole
    public var cause: Cause

    public var kind: String { "\(role.rawValue).\(cause.rawValue)" }
}

/// The one conformance of `VolumeMeasuring` (estimation design, Inside the volume step).
/// `prepare` runs the shape models; `measure` reads only the request's masks, depth, poses and
/// card corners, and `prepare`'s recorded output.
public struct StandardVolume: VolumeMeasuring {
    private let models: any ModelProvider
    private let order: EstimateOrder
    private let methods: [any VolumeMethod]
    private let wait: ModelWait
    private let log: Log

    public init(
        models: any ModelProvider, order: EstimateOrder, methods: [any VolumeMethod] = StandardVolume.table,
        wait: ModelWait = ModelWait(), log: Log = Log(category: "Capture")
    ) {
        self.models = models
        self.order = order
        self.methods = methods
        self.wait = wait
        self.log = log
    }

    // MARK: prepare

    enum Blob {
        static let reconstruction = "reconstruction"
        static let completion = "completion"
        static let stereo = "stereo"
    }

    /// The `reconstruction` blob: the model's output with the threshold it shipped with.
    struct RecordedReconstruction: Codable, Sendable {
        var reconstruction: Reconstruction
        var scaleThreshold: Double
    }

    public func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
        var output = VolumeModelOutput(runs: [])
        do {
            try await prepare(request, &output)
            return output
        } catch let error as CancellationError {
            throw error
        } catch {
            throw VolumeFailure(output: output, cause: error)
        }
    }

    private func prepare(_ request: VolumeRequest, _ output: inout VolumeModelOutput) async throws {
        // One after the other: a model that answers is let go before the next loads (14.4).
        let reconstruction = try await reconstruct(request, &output)
        if let (identity, recorded) = reconstruction {
            output.models.append(RecordedModel(role: .reconstruction, identity: identity))
            output.blobs[Blob.reconstruction] = try JSONEncoder().encode(recorded)
        }
        let top = request.top
        let usableDepth = top.depth.flatMap { DepthUse.isUsable(hasDepthSensor: request.hasDepthSensor, mask: top.mask, depth: $0) ? $0 : nil }
        if let usableDepth, let (identity, blob) = try await complete(request, depth: usableDepth, &output) {
            output.models.append(RecordedModel(role: .depthCompletion, identity: identity))
            output.blobs[Blob.completion] = blob
        }
        // The points placed from two photos read photo pixels, so they are placed here (4.21).
        if request.path == .twoView, let oblique = request.oblique {
            let surface = Self.surface(request, depth: usableDepth, reconstruction: reconstruction?.1.reconstruction)
            let points = try StereoPoints.place(top: top, oblique: oblique, surface: surface?.pixels ?? [], card: request.card)
            output.blobs[Blob.stereo] = try StereoPoints.encoded(points)
        }
    }

    private func reconstruct(_ request: VolumeRequest, _ output: inout VolumeModelOutput) async throws -> (ModelIdentity, RecordedReconstruction)? {
        try await run(.reconstruction, &output, isCarried: { try models.reconstruction() != nil }) { [models] in
            guard let model = try models.reconstruction() else { return nil }
            let reconstruction = try await model.reconstruct(photo: request.top.photo, lens: request.top.lens)
            return (model.identity, RecordedReconstruction(reconstruction: reconstruction, scaleThreshold: model.scaleThreshold))
        }
    }

    /// The resting surface: in depth where depth is usable, otherwise in the reconstruction.
    /// Nothing is the refusal `noSurface`.
    private static func surface(_ request: VolumeRequest, depth: DepthMap?, reconstruction: Reconstruction?) -> RestingSurface? {
        let source: RestingSurface.Source
        if let depth {
            source = .depth(depth)
        } else if let reconstruction {
            source = .reconstruction(reconstruction.depth)
        } else {
            return nil
        }
        return RestingSurface.find(mask: request.top.mask, lens: request.top.lens, in: source, card: request.card)
    }

    private func complete(_ request: VolumeRequest, depth: DepthMap, _ output: inout VolumeModelOutput) async throws -> (ModelIdentity, Data)? {
        try await run(.depthCompletion, &output, isCarried: { try models.depthCompletion() != nil }) { [models] in
            guard let model = try models.depthCompletion() else { return nil }
            let image = try await model.complete(photo: request.top.photo, lens: request.top.lens, depth: depth)
            return (model.identity, try JSONEncoder().encode(image))
        }
    }

    /// Runs one shape model, the loading of its weights included, between its own start and end
    /// lines, and adds what became of it to the `runs` of `output`. Nothing where it gives no answer, and where
    /// `work` finds that the build carries none. Throws only where the capture is cancelled.
    private func run<Output: Sendable>(
        _ role: ModelRole, _ output: inout VolumeModelOutput, isCarried: () throws -> Bool, _ work: @escaping @Sendable () async throws -> Output?
    ) async throws -> Output? {
        let limit = try await wait.nextLimit()
        guard wait.claim(role) else {
            // One that fails its load checks is carried.
            if (try? isCarried()) ?? true { output.runs?.append(ended(role, .busy, after: .zero)) }
            return nil
        }
        let start = ContinuousClock.now
        log.info("model.start", .code(role.rawValue))
        do {
            // `work` has let its model go when it returns, so the next may load.
            let answer = try await wait.output(of: role, within: limit) { [wait] in
                defer { wait.release() }
                return try await work()
            }
            if answer != nil {
                output.runs?.append(ended(role, .answered, after: ContinuousClock.now - start))
            } else {
                log.info("model.end", .code(role.rawValue), .ms(since: start))
            }
            return answer
        } catch let error as ShapeModelError {
            output.runs?.append(ended(role, error.cause == .failed ? .failed : .timeout, after: ContinuousClock.now - start))
            return nil
        } catch {
            log.info("model.end", .code(role.rawValue), .ms(since: start))
            throw error
        }
    }

    /// Logs the end of a shape model that was due, and gives its record.
    private func ended(_ role: ModelRole, _ result: ModelRun.Result, after time: Duration) -> ModelRun {
        let run = ModelRun(role: role, result: result, milliseconds: Int(time / .milliseconds(1)))
        log.info("model.end", .code(role.rawValue), .ms(run.milliseconds), .named("result", .code(result.rawValue)))
        return run
    }

    // MARK: measure

    public func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
        let top = request.top
        var result = VolumeResult(order: order.path(request.path, userOrder: request.userOrder, carried: methods.map(\.name)))
        func refused(_ reason: RefusalReason) -> VolumeResult {
            result.refusal = reason
            return result
        }

        result.depthCoverage = top.depth.map { DepthUse.coverage(mask: top.mask, depth: $0) }
        let usableDepth = top.depth.flatMap { DepthUse.isUsable(hasDepthSensor: request.hasDepthSensor, mask: top.mask, depth: $0) ? $0 : nil }
        let recorded = models.blobs[Blob.reconstruction].flatMap { try? JSONDecoder().decode(RecordedReconstruction.self, from: $0) }
        let completion = usableDepth == nil ? nil : models.blobs[Blob.completion].flatMap { try? JSONDecoder().decode(DepthImage.self, from: $0) }
        result.ownScaleReliability = recorded?.reconstruction.reliability

        guard let surface = Self.surface(request, depth: usableDepth, reconstruction: recorded?.reconstruction) else {
            return refused(.noSurface)
        }
        result.surface = surface.facts
        if let refusal = surface.refusal { return refused(refusal) }

        // Every method the capture allows, in the table's order.
        let reconstruction = recorded?.reconstruction
        let twoView = request.path == .twoView
        let points = twoView ? models.blobs[Blob.stereo].map(StereoPoints.decoded) ?? [] : []
        result.stereoPoints = twoView ? points.count : nil
        let cardPlane = twoView ? request.card.flatMap { CardPose.solve($0, lens: top.lens, pose: top.pose) } : nil
        let capture = MethodCapture(
            request: request, depthUsable: usableDepth != nil, reconstruction: reconstruction, scaleThreshold: recorded?.scaleThreshold,
            completion: completion, surface: surface, reconstructionPlane: reconstruction.flatMap { surface.plane(through: $0.depth) },
            scaledFactor: zip(usableDepth, reconstruction).flatMap { Self.scaledFactor(depth: $0, reconstruction: $1.depth, mask: top.mask) },
            cardFactor: zip(zip(cardPlane, request.card), reconstruction).flatMap {
                Self.cardFactor(plane: $0.0, card: $0.1, reconstruction: $1.depth, top: top)
            },
            stereoFactor: points.count >= StereoPoints.pointsNeeded
                ? reconstruction.flatMap { Self.stereoFactor(points, reconstruction: $0.depth, mask: top.mask) } : nil
        )
        result.depthScaleFactor = capture.scaledFactor
        let centre = Self.foodCentre(top.mask)
        func millimetresPerPixel(_ plane: Plane?) -> Double? {
            zip(plane, centre).flatMap { plane, centre in plane.depth(along: top.lens.ray(x: centre.x, y: centre.y)).map { $0 / top.lens.fx } }
        }
        result.ownScale = millimetresPerPixel(capture.reconstructionPlane)

        let number = Dictionary(request.foods.map { ($0.index, $0.number) }) { first, _ in first }
        // In 2-view every method's columns are cut by the oblique photo (4.5).
        let carve = twoView ? request.oblique.map { HeightGrid.Carve(top: top, oblique: $0) } : nil
        if let oblique = request.oblique, twoView {
            for food in request.foods where oblique.mask.count(of: food.index) == 0 {
                result.foodNotes[food.number] = .topDownOnly
            }
        }
        var worked: [MethodName: (surface: MethodSurface, grid: HeightGrid)] = [:]
        for method in methods {
            guard let surface = method.surface(in: capture) else { continue }
            let grid = HeightGrid.build(depth: surface.depth, scale: surface.scale, plane: surface.plane, mask: top.mask)
            var volumes: [Int: Double] = [:]
            for (food, volume) in grid.volumes(carvedBy: carve) {
                if let number = number[food] { volumes[number] = volume }
            }
            result.methods.append(MethodVolumes(method: method.name, volumes: volumes, mayBeChosen: surface.mayBeChosen))
            worked[method.name] = (surface, grid)
        }

        guard let entry = result.order.chosen(among: result.methods), let chosen = entry.name else {
            return refused(request.path == .oneView ? .noScale : .noCard)
        }
        // A blend's methods, in the order they were worked out; a method is its own.
        let named = result.methods.filter { measured in
            if case .blend(_, let weights) = entry { weights[measured.method] != nil } else { measured.method == chosen }
        }
        // A blend gives a food a volume only where every one of its methods does (4.22).
        let measuredFoods = request.foods.filter { food in named.allSatisfy { $0.volumes[food.number] != nil } }
        guard !measuredFoods.isEmpty, let first = named.first, let firstWorked = worked[first.method] else {
            return refused(.noVolume)
        }

        result.chosen = chosen
        result.scaleAtSurface = millimetresPerPixel(firstWorked.surface.plane)
        result.heightSteps = firstWorked.grid.heightSteps
        for food in request.foods where food.kind == .liquid {
            result.foodNotes[food.number] = measuredFoods.contains(food) ? .liquidMeasured : .liquidLeftOut
        }
        return result
    }

    /// The centre of the top-down food area, in photo pixels.
    private static func foodCentre(_ mask: FoodMask) -> PixelPoint? {
        let width = mask.size.width
        var (sumX, sumY, count) = (0.0, 0.0, 0.0)
        for (pixel, food) in mask.indices.enumerated() where FoodList.isFoodArea(Int(food)) {
            sumX += Double(pixel % width) + 0.5
            sumY += Double(pixel / width) + 0.5
            count += 1
        }
        guard count > 0 else { return nil }
        return PixelPoint(
            x: sumX / count * Double(mask.photo.width) / Double(width), y: sumY / count * Double(mask.photo.height) / Double(mask.size.height)
        )
    }

    /// What the reconstruction's distances are multiplied by for the scale of the depth readings:
    /// the median ratio of the two over the food's readings.
    public static func scaledFactor(depth: DepthMap, reconstruction: DepthImage, mask: FoodMask) -> Double? {
        let readings = DepthSampler(readings: depth, at: mask.size)
        let shape = DepthSampler(reconstruction, at: mask.size)
        let classes = mask.indices
        var ratios: [Double] = []
        for y in 0..<mask.size.height {
            for x in 0..<mask.size.width where FoodList.isFoodArea(Int(classes[y * mask.size.width + x])) {
                guard readings.nearestIsValid(x: x, y: y), let measured = readings.value(x: x, y: y), let own = shape.value(x: x, y: y), own > 0
                else { continue }
                ratios.append(measured / own)
            }
        }
        return ratios.median
    }

    static func cardFactor(plane: Plane, card: CardCorners, reconstruction: DepthImage, top: ViewInput) -> Double? {
        let size = top.mask.size
        let lens = top.lens.scaled(to: size)
        let shape = DepthSampler(reconstruction, at: size)
        let (toPhotoX, toPhotoY) = (Double(top.size.width) / Double(size.width), Double(top.size.height) / Double(size.height))
        var ratios: [Double] = []
        for y in 0..<size.height {
            for x in 0..<size.width where card.contains(PixelPoint(x: (Double(x) + 0.5) * toPhotoX, y: (Double(y) + 0.5) * toPhotoY)) {
                guard let own = shape.value(x: x, y: y), own > 0, let depth = plane.depth(along: lens.ray(x: Double(x) + 0.5, y: Double(y) + 0.5))
                else { continue }
                ratios.append(depth / own)
            }
        }
        return ratios.median
    }

    static func stereoFactor(_ points: [StereoPoints.Point], reconstruction: DepthImage, mask: FoodMask) -> Double? {
        let size = mask.size
        let shape = DepthSampler(reconstruction, at: size)
        let (toMaskX, toMaskY) = (Double(size.width) / Double(mask.photo.width), Double(size.height) / Double(mask.photo.height))
        let ratios: [Double] = points.compactMap { point in
            let (x, y) = (Int(point.pixel.x * toMaskX), Int(point.pixel.y * toMaskY))
            guard x >= 0, y >= 0, x < size.width, y < size.height, let own = shape.value(x: x, y: y), own > 0 else { return nil }
            return point.depth / own
        }
        return ratios.median
    }

    // MARK: the method table

    /// The methods of the table in section 4, in its order.
    public static let table: [any VolumeMethod] = [
        TableMethod(name: .depth) { capture in
            guard capture.depthUsable, let sensor = capture.request.top.depth else { return nil }
            // With usable depth the surface was found in these readings, so its plane is the image's.
            return MethodSurface(depth: depthImage(sensor: sensor, capture: capture), scale: 1, plane: capture.surface.plane, mayBeChosen: true)
        },
        TableMethod(name: .fused) { capture in
            guard capture.depthUsable, let image = capture.completion else { return nil }
            return capture.surface.plane(through: image).map { MethodSurface(depth: image, scale: 1, plane: $0, mayBeChosen: true) }
        },
        TableMethod(name: .scaled) { capture in
            guard capture.depthUsable, let image = capture.reconstruction?.depth, let plane = capture.reconstructionPlane,
                  let factor = capture.scaledFactor
            else { return nil }
            return MethodSurface(depth: image, scale: factor, plane: plane.scaled(by: factor), mayBeChosen: true)
        },
        TableMethod(name: .card) { capture in
            guard let image = capture.reconstruction?.depth, let plane = capture.reconstructionPlane, let factor = capture.cardFactor
            else { return nil }
            return MethodSurface(depth: image, scale: factor, plane: plane.scaled(by: factor), mayBeChosen: true)
        },
        TableMethod(name: .stereo) { capture in
            guard let image = capture.reconstruction?.depth, let plane = capture.reconstructionPlane, let factor = capture.stereoFactor
            else { return nil }
            return MethodSurface(depth: image, scale: factor, plane: plane.scaled(by: factor), mayBeChosen: true)
        },
        TableMethod(name: .own) { capture in
            guard let reconstruction = capture.reconstruction, let plane = capture.reconstructionPlane, let threshold = capture.scaleThreshold
            else { return nil }
            return MethodSurface(depth: reconstruction.depth, scale: 1, plane: plane, mayBeChosen: reconstruction.reliability >= threshold)
        },
    ]

    private struct TableMethod: VolumeMethod {
        let name: MethodName
        let make: @Sendable (MethodCapture) -> MethodSurface?

        func surface(in capture: MethodCapture) -> MethodSurface? { make(capture) }
    }

    /// The `depth` method's image, at the mask's size: the sensor's depth sampled bilinearly from
    /// readings only and, at a food pixel with no reading among its four neighbours, the `scaled`
    /// image or, with no reconstruction, the sensor's own distance whatever its confidence (Q65).
    private static func depthImage(sensor: DepthMap, capture: MethodCapture) -> DepthImage {
        let top = capture.request.top
        let size = top.mask.size
        let readings = DepthSampler(readings: sensor, at: size)
        let (fallback, factor) = zip(capture.reconstruction, capture.scaledFactor).map { (DepthSampler($0.depth, at: size), $1) }
            ?? (DepthSampler(sensor, at: size), 1)
        let classes = top.mask.indices
        var distances = [Float](repeating: .nan, count: size.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let pixel = y * size.width + x
                if let distance = readings.value(x: x, y: y) {
                    distances[pixel] = Float(distance)
                } else if FoodList.isFoodArea(Int(classes[pixel])), let distance = fallback.value(x: x, y: y) {
                    distances[pixel] = Float(distance * factor)
                }
            }
        }
        return DepthImage(size: size, lens: top.lens.scaled(to: size), millimetres: distances)
    }
}

private func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    if let a, let b { (a, b) } else { nil }
}
