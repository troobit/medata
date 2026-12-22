import Foundation
import Platform

/// The one conformance of `VolumeMeasuring` (estimation design, Inside the volume step). Every method
/// is a depth image of the top-down photo, a scale that multiplies it, and the resting surface as that
/// scaled image shows it; one integrator, `HeightGrid`, turns those into volumes. A new method is one
/// more row of the method table (4.23).
public struct StandardVolume: VolumeMeasuring {
    /// Each shape model's limit (14.6).
    public static let modelLimit = Duration.seconds(30)

    let reconstruction: (any ReconstructionModel)?
    let depthCompletion: any DepthCompletionModel
    /// The build's.
    let order: EstimateOrder
    let rows: [MethodRow]
    let log: Log
    /// Times the shape models' limit; the log's durations are read from `ContinuousClock`.
    let clock: any Clock<Duration>

    public init(
        reconstruction: (any ReconstructionModel)?, depthCompletion: any DepthCompletionModel, order: EstimateOrder,
        log: Log = Log(category: "Capture"), clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.init(reconstruction: reconstruction, depthCompletion: depthCompletion, order: order, rows: MethodRow.table, log: log, clock: clock)
    }

    init(
        reconstruction: (any ReconstructionModel)?, depthCompletion: any DepthCompletionModel, order: EstimateOrder,
        rows: [MethodRow], log: Log, clock: any Clock<Duration>
    ) {
        self.reconstruction = reconstruction
        self.depthCompletion = depthCompletion
        self.order = order
        self.rows = rows
        self.log = log
        self.clock = clock
    }

    /// The methods the build carries, in the table's order: what Settings › Capture lists (13.12).
    public static let carried: [MethodName] = MethodRow.table.map(\.name)

    /// The methods this step works out, in its rows' order.
    var methods: [MethodName] {
        rows.map(\.name)
    }

    // MARK: Prepare

    /// Runs the shape models one after the other, each released before the next is loaded (14.4): the
    /// reconstruction model where there is one, then the depth-completion model where depth is usable.
    /// A model that throws or runs past its limit makes this throw a `ShapeModelError` naming it. In
    /// 2-view it then places points from the two photos (4.21).
    public func prepare(_ request: VolumeRequest) async throws -> VolumeModelOutput {
        var output = VolumeModelOutput(models: [], blobs: [:])
        let top = request.top
        var reconstructed: DepthImage?
        if let reconstruction {
            let made = try await run(.reconstruction) { try await reconstruction.reconstruct(photo: top.photo, lens: top.lens) }
            let blob = ReconstructionBlob(depth: made.depth, reliability: made.reliability, scaleThreshold: reconstruction.scaleThreshold)
            output.blobs[Blob.reconstruction] = try Blob.encode(blob)
            output.models.append(ModelRun(role: .reconstruction, identity: reconstruction.identity))
            reconstructed = made.depth
        }
        let usable = DepthUse.assess(top, hasDepthSensor: request.hasDepthSensor).usable
        if usable, let depth = top.depth {
            let completion = depthCompletion
            let made = try await run(.depthCompletion) { try await completion.complete(photo: top.photo, lens: top.lens, depth: depth) }
            output.blobs[Blob.completion] = try Blob.encode(made)
            output.models.append(ModelRun(role: .depthCompletion, identity: completion.identity))
        }
        if request.path == .twoView, let oblique = request.oblique {
            try Task.checkCancellation()
            // Candidates may lie on the surface the food rests on, found as `measure` finds it.
            let surface = RestingSurface.find(top: top, depthUsable: usable, reconstruction: reconstructed, card: request.card)
            let points = try StereoPoints.place(top: top, oblique: oblique, surface: surface?.pixels ?? [], card: request.card)
            output.blobs[Blob.stereo] = try Blob.encode(StereoBlob(points: points))
        }
        return output
    }

    /// One shape model's run, between its `model.start` and `model.end` lines, raced against its limit.
    private func run<Output: Sendable>(
        _ role: ModelRole, _ body: @escaping @Sendable () async throws -> Output
    ) async throws -> Output {
        log.info("model.start", .code(role.rawValue))
        let start = ContinuousClock.now
        defer { log.info("model.end", .code(role.rawValue), .ms(since: start)) }
        let clock = clock
        do {
            return try await withThrowingTaskGroup(of: Output?.self) { group in
                group.addTask { try await body() }
                group.addTask {
                    try await Self.sleep(on: clock, for: Self.modelLimit)
                    return nil
                }
                defer { group.cancelAll() }
                guard let first = try await group.next(), let output = first else {
                    throw ShapeModelError(role: role, failure: .timedOut)
                }
                return output
            }
        } catch let error as ShapeModelError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ShapeModelError(role: role, failure: .failed)
        }
    }

    private static func sleep<C: Clock>(on clock: C, for duration: Duration) async throws where C.Duration == Duration {
        try await clock.sleep(until: clock.now.advanced(by: duration), tolerance: nil)
    }

    // MARK: Measure

    /// Pure and synchronous. Reads the request's masks, depth, poses and card corners and `prepare`'s
    /// recorded output, and no photo pixels. In 2-view every method's volumes are carved by the
    /// oblique photo's outline (4.5, 4.6).
    public func measure(_ request: VolumeRequest, _ models: VolumeModelOutput) -> VolumeResult {
        let order = order.order(for: request.path, userOrder: request.userOrder, methods: methods)
        var result = VolumeResult(
            methods: [], chosen: nil, order: order, refusal: nil, surface: nil, depthCoverage: nil, depthScaleFactor: nil,
            ownScale: nil, ownScaleReliability: nil, scaleAtSurface: nil, stereoPoints: nil, foodNotes: [:], heightSteps: 0
        )
        let top = request.top
        let (coverage, usable) = DepthUse.assess(top, hasDepthSensor: request.hasDepthSensor)
        result.depthCoverage = coverage
        let reconstruction = models.blobs[Blob.reconstruction].flatMap { try? JSONDecoder().decode(ReconstructionBlob.self, from: $0) }
        let completion = models.blobs[Blob.completion].flatMap { try? JSONDecoder().decode(DepthImage.self, from: $0) }
        result.ownScaleReliability = reconstruction?.reliability
        let twoView = request.path == .twoView
        let stereo = twoView ? models.blobs[Blob.stereo].flatMap { try? JSONDecoder().decode(StereoBlob.self, from: $0) }?.points : nil
        result.stereoPoints = stereo?.count
        let outline = twoView ? request.oblique.map { ObliqueOutline(top: top.pose, oblique: $0.pose, lens: $0.lens, mask: $0.mask) } : nil
        if let outline {
            for food in request.foods where !outline.shows(food.classIndex) {
                result.foodNotes[food.number] = .topDownOnly
            }
        }

        // The resting surface: found once, from depth where it is usable (Decision 7).
        guard let surface = RestingSurface.find(top: top, depthUsable: usable, reconstruction: reconstruction?.depth, card: request.card) else {
            result.refusal = .noSurface
            return result
        }
        result.surface = surface.facts
        if surface.isUneven(depthUsable: usable) {
            result.refusal = .unevenSurface
            return result
        }

        let inputs = MethodInputs(
            rays: MaskRays(mask: top.mask, lens: top.lens), foods: request.foods, surface: surface, depthUsable: usable,
            sensor: usable ? top.depth.map(DepthReader.readings) : nil, reconstruction: reconstruction, completion: completion,
            card: twoView ? request.card.flatMap { try? CardPose.solve($0, lens: top.lens, pose: top.pose) } : nil, stereo: stereo
        )
        result.depthScaleFactor = inputs.scaledFactor
        result.ownScale = inputs.reconstructionPlane.flatMap(inputs.millimetresPerPixel)

        // Every row the capture allows, in the table's order.
        var grids: [MethodName: (grid: HeightGrid, plane: Plane)] = [:]
        for row in rows {
            guard let setUp = row.setUp(inputs) else { continue }
            var grid = HeightGrid.build(reader: setUp.depth, plane: setUp.plane, rays: inputs.rays, foods: request.foods)
            if let outline { grid = grid.carved(by: outline, foods: request.foods) }
            result.methods.append(MethodVolumes(method: row.name, volumes: grid.volumes(), mayBeChosen: setUp.mayBeChosen))
            grids[row.name] = (grid, setUp.plane)
        }

        guard let entry = order.chosen(from: result.methods) else {
            result.refusal = request.path == .oneView ? .noScale : .noCard
            return result
        }
        let (name, measuredBy, volumes) = Self.chosen(entry, methods: result.methods)
        guard !volumes.isEmpty, let facts = grids[measuredBy] else {
            result.refusal = .noVolume
            return result
        }
        result.chosen = name
        result.heightSteps = facts.grid.heightSteps
        result.scaleAtSurface = inputs.millimetresPerPixel(facts.plane)
        for food in request.foods where food.kind == .liquid {
            result.foodNotes[food.number] = volumes[food.number] == nil ? .liquidLeftOut : .liquidMeasured
        }
        return result
    }

    /// The chosen entry's name, the method whose grid gives its facts (a blend's first), and the foods
    /// it gives a volume: for a blend, those every method it names gives one.
    private static func chosen(_ entry: OrderEntry, methods: [MethodVolumes]) -> (MethodName, MethodName, [Int: Double]) {
        let volumes = { (name: MethodName) in methods.first { $0.method == name }?.volumes ?? [:] }
        switch entry {
        case .blend(let name, let weights):
            let first = weights.first?.method ?? name
            let parts = weights.map { volumes($0.method) }
            let shared = volumes(first).filter { food in parts.allSatisfy { $0[food.key] != nil } }
            return (name, first, shared)
        case .method(let name):
            return (name, name, volumes(name))
        case .remote:
            return (MethodName(entry.key), MethodName(entry.key), [:])
        }
    }
}

/// The names and encoding of the volume step's blobs in `VolumeModelOutput`.
enum Blob {
    static let reconstruction = "reconstruction"
    static let completion = "completion"
    static let stereo = "stereo"

    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }
}

/// The reconstruction model's output as recorded: its depth image at its own scale, its reliability,
/// and the threshold shipped with the model that made it, so that `measure` replays from the record
/// alone whichever model made it.
struct ReconstructionBlob: Codable {
    var depth: DepthImage
    var reliability: Double
    var scaleThreshold: Double
}

/// What every row of the method table reads for one capture.
struct MethodInputs {
    let rays: MaskRays
    let foods: [VolumeFood]
    let surface: RestingSurface
    let depthUsable: Bool
    /// The sensor's readings, where depth is usable.
    let sensor: DepthReader?
    let reconstruction: ReconstructionBlob?
    let completion: DepthImage?
    /// The reconstruction at its own scale.
    let reconstructionImage: DepthReader?
    /// The reconstruction's plane, fitted once at its own scale through the surface pixels.
    let reconstructionPlane: Plane?
    /// The factor of 4.12, where depth is usable and there is a reconstruction.
    let scaledFactor: Double?
    /// The `card` factor, where the card passed its checks and there is a reconstruction.
    let cardFactor: Double?
    /// The `stereo` factor, where 20 or more points were placed and there is a reconstruction.
    let stereoFactor: Double?

    /// Points placed from two photos needed for `stereo` (4.21, Q39).
    static let stereoPointsNeeded = 20

    init(
        rays: MaskRays, foods: [VolumeFood], surface: RestingSurface, depthUsable: Bool, sensor: DepthReader?,
        reconstruction: ReconstructionBlob?, completion: DepthImage?, card: CardPose? = nil, stereo: [PlacedPoint]? = nil
    ) {
        self.rays = rays
        self.foods = foods
        self.surface = surface
        self.depthUsable = depthUsable
        self.sensor = sensor
        self.reconstruction = reconstruction
        self.completion = completion
        let image = reconstruction.map { DepthReader.image($0.depth) }
        reconstructionImage = image
        reconstructionPlane = image.flatMap { Self.plane(through: $0, surface: surface, rays: rays) }
        scaledFactor = Self.scaledFactor(sensor: sensor, reconstruction: image, foods: foods, rays: rays)
        cardFactor = card.flatMap { Self.cardFactor($0, reconstruction: image, rays: rays) }
        stereoFactor = stereo.flatMap { Self.stereoFactor($0, reconstruction: image, lens: rays.lens) }
    }

    /// The reconstruction at the `scaled` factor.
    var scaledImage: DepthReader? {
        guard let factor = scaledFactor, let image = reconstructionImage else { return nil }
        return image.scaled(by: factor)
    }

    /// The reconstruction and its plane at a factor: the rows that size the reconstruction by
    /// something other than itself.
    func reconstruction(at factor: Double?) -> MethodRow.SetUp? {
        guard let factor, let image = reconstructionImage, let plane = reconstructionPlane else { return nil }
        return MethodRow.SetUp(depth: image.scaled(by: factor), plane: plane.scaled(by: factor), mayBeChosen: true)
    }

    /// A plane fitted by the one fit through a depth image at the surface pixels (Decision 7).
    func plane(through depth: DepthReader) -> Plane? {
        Self.plane(through: depth, surface: surface, rays: rays)
    }

    private static func plane(through depth: DepthReader, surface: RestingSurface, rays: MaskRays) -> Plane? {
        PlaneFit.fit(surface.pixels.compactMap { depth.point(rays.ray($0)) })?.plane
    }

    /// The median, over food pixels with a depth reading, of depth's distance divided by the
    /// reconstruction's at that pixel.
    private static func scaledFactor(sensor: DepthReader?, reconstruction: DepthReader?, foods: [VolumeFood], rays: MaskRays) -> Double? {
        guard let sensor, let reconstruction else { return nil }
        let classes = Set(foods.map(\.classIndex))
        var ratios: [Double] = []
        for pixel in rays.mask.classes.indices where classes.contains(Int(rays.mask.classes[pixel])) {
            let ray = rays.ray(pixel)
            if let depth = sensor.distance(ray), let own = reconstruction.distance(ray), own > 0 { ratios.append(depth / own) }
        }
        return ratios.isEmpty ? nil : median(ratios)
    }

    /// The median, over the top-down mask pixels inside the card, of the card plane's depth divided
    /// by the reconstruction's at that pixel.
    private static func cardFactor(_ card: CardPose, reconstruction: DepthReader?, rays: MaskRays) -> Double? {
        guard let reconstruction else { return nil }
        let mask = rays.mask
        let corners = card.corners.map { corner in
            PixelPoint(x: rays.lens.cx + rays.lens.fx * corner.x / corner.z, y: rays.lens.cy + rays.lens.fy * corner.y / corner.z)
        }
        var ratios: [Double] = []
        for pixel in mask.classes.indices {
            let centre = PixelPoint(x: (Double(pixel % mask.size.width) + 0.5) * mask.scale, y: (Double(pixel / mask.size.width) + 0.5) * mask.scale)
            guard RestingSurface.isInside(centre, corners) else { continue }
            let ray = rays.ray(pixel)
            if let onCard = card.plane.meeting(ray), let own = reconstruction.distance(ray), own > 0 { ratios.append(onCard.z / own) }
        }
        return ratios.isEmpty ? nil : median(ratios)
    }

    /// The median, over the points placed, of each point's depth divided by the reconstruction's at
    /// its pixel; nil with fewer than 20 points.
    private static func stereoFactor(_ points: [PlacedPoint], reconstruction: DepthReader?, lens: LensParameters) -> Double? {
        guard points.count >= stereoPointsNeeded, let reconstruction else { return nil }
        let ratios = points.compactMap { point -> Double? in
            let ray = SIMD2((point.pixel.x - lens.cx) / lens.fx, (point.pixel.y - lens.cy) / lens.fy)
            return reconstruction.distance(ray).flatMap { $0 > 0 ? point.depth / $0 : nil }
        }
        return ratios.isEmpty ? nil : median(ratios)
    }

    /// Millimetres per top-down photo pixel where a plane lies under the food area's centroid.
    func millimetresPerPixel(_ plane: Plane) -> Double? {
        let centre = rays.centroid(of: rays.foodArea)
        return plane.meeting(rays.ray(x: centre.x, y: centre.y)).map { $0.z / rays.lens.fx }
    }
}

/// One row of the method table: for a capture, the method's depth image already scaled, the plane its
/// heights are measured from, and whether it may be chosen; or nil where it is not worked out.
struct MethodRow: Sendable {
    struct SetUp {
        var depth: DepthReader
        var plane: Plane
        var mayBeChosen: Bool
    }

    let name: MethodName
    let setUp: @Sendable (MethodInputs) -> SetUp?

    /// The rows of the method table (4.10), in its order.
    static let table = [depth, fused, scaled, card, stereo, own]

    /// The sensor's depth; at a food pixel with no reading among its four neighbours, the `scaled`
    /// image where there is a reconstruction, and otherwise no point.
    static let depth = MethodRow(name: .depth) { inputs in
        guard inputs.depthUsable, let sensor = inputs.sensor else { return nil }
        let image = sensor.orElse(inputs.scaledImage)
        return inputs.plane(through: image).map { SetUp(depth: image, plane: $0, mayBeChosen: true) }
    }

    /// The completed surface, at depth's scale.
    static let fused = MethodRow(name: .fused) { inputs in
        guard inputs.depthUsable, let completion = inputs.completion else { return nil }
        let image = DepthReader.image(completion)
        return inputs.plane(through: image).map { SetUp(depth: image, plane: $0, mayBeChosen: true) }
    }

    /// The reconstruction, sized so that its distances agree with depth's.
    static let scaled = MethodRow(name: .scaled) { inputs in
        inputs.depthUsable ? inputs.reconstruction(at: inputs.scaledFactor) : nil
    }

    /// The reconstruction, sized by the card in 2-view (4.15).
    static let card = MethodRow(name: .card) { inputs in
        inputs.reconstruction(at: inputs.cardFactor)
    }

    /// The reconstruction, sized to agree with the points placed from the two photos (4.21).
    static let stereo = MethodRow(name: .stereo) { inputs in
        inputs.reconstruction(at: inputs.stereoFactor)
    }

    /// The reconstruction at its own scale, which may be chosen when its reliability is at or above the
    /// model's threshold (4.14).
    static let own = MethodRow(name: .own) { inputs in
        guard let reconstruction = inputs.reconstruction, let image = inputs.reconstructionImage,
              let plane = inputs.reconstructionPlane else { return nil }
        return SetUp(depth: image, plane: plane, mayBeChosen: reconstruction.reliability >= reconstruction.scaleThreshold)
    }
}
