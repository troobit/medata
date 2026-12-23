import Foundation
import Testing
@testable import Estimation

/// `StandardVolume` with one photo: the shape models, the method table, the chosen method and the
/// volume step's refusals (4.1 to 4.4, 4.7, 4.10 to 4.14, 4.17, 4.20, 4.23, 7.1, 14.4, 14.6).
struct StandardVolumeTests {
    static let dome = Scene(solids: [Solid(.hemisphere(radius: 40), classIndex: Scores.rice)])
    /// In cm³.
    static let domeVolume = 2 * Double.pi * 40 * 40 * 40 / 3 / 1000
    static let capture = VolumeCapture(dome)

    // MARK: Prepare

    @Test func prepareRecordsTheReconstructionWithAModelAndTheCompletionOnlyWithUsableDepth() async throws {
        let output = try await Self.capture.volume().prepare(Self.capture.request)
        #expect(output.blobs.keys.sorted() == ["completion", "reconstruction"])
        #expect(output.models.map(\.identity.version) == ["reconstruction-test", "completion-test"])
        #expect(output.models.map(\.role) == [.reconstruction, .depthCompletion])
        let blob = try JSONDecoder().decode(ReconstructionBlob.self, from: try #require(output.blobs["reconstruction"]))
        #expect(blob.depth.millimetres.elementsEqual(Self.capture.reconstruction.depth.millimetres) { $0.bitPattern == $1.bitPattern })
        #expect(blob.reliability == 1 && blob.scaleThreshold == 0.5)
        #expect(try JSONDecoder().decode(VolumeModelOutput.self, from: JSONEncoder().encode(output)) == output)

        let noSensor = VolumeCapture(Self.dome, hasDepthSensor: false)
        let reconstructionOnly = try await noSensor.volume().prepare(noSensor.request)
        #expect(reconstructionOnly.blobs.keys.sorted() == ["reconstruction"])
        #expect(reconstructionOnly.models.map(\.identity.version) == ["reconstruction-test"])

        let completionOnly = try await Self.capture.volume(withReconstruction: false).prepare(Self.capture.request)
        #expect(completionOnly.blobs.keys.sorted() == ["completion"])
        #expect(completionOnly.models.map(\.identity.version) == ["completion-test"])
    }

    @Test func theShapeModelsRunOneAfterTheOtherEachBetweenItsOwnLogLines() async throws {
        let calls = ModelCalls()
        let lines = LogLines()
        _ = try await Self.capture.volume(calls: calls, log: lines.log).prepare(Self.capture.request)
        #expect(calls.all == ["reconstruction.start", "reconstruction.end", "completion.start", "completion.end"])
        let all = lines.all
        try #require(all.count == 4)
        #expect(all[0] == "event=model.start code=reconstruction")
        #expect(all[1].hasPrefix("event=model.end code=reconstruction ms="))
        #expect(all[2] == "event=model.start code=depth_completion")
        #expect(all[3].hasPrefix("event=model.end code=depth_completion ms="))
    }

    @Test(arguments: [
        (FakeAct.fails, FakeAct.returns, ShapeModelError(role: .reconstruction, failure: .failed), "reconstruction failed"),
        (.hangs, .returns, ShapeModelError(role: .reconstruction, failure: .timedOut), "reconstruction timed out"),
        (.returns, .fails, ShapeModelError(role: .depthCompletion, failure: .failed), "depth_completion failed"),
    ])
    func aShapeModelThatThrowsOrRunsPastItsLimitFailsPrepareNamingIt(
        reconstruction: FakeAct, completion: FakeAct, expected: ShapeModelError, kind: String
    ) async {
        // Every limit passes at once on this clock, so only a model that has not returned misses it.
        let clock: any Clock<Duration> = reconstruction == .hangs ? ImmediateClock() : ContinuousClock()
        let volume = Self.capture.volume(reconstructionAct: reconstruction, completionAct: completion, clock: clock)
        await #expect(throws: expected) { try await volume.prepare(Self.capture.request) }
        #expect(expected.kind == kind)
    }

    @Test func aCompletionModelPastItsLimitFailsPrepare() async {
        let volume = Self.capture.volume(withReconstruction: false, completionAct: .hangs, clock: ImmediateClock())
        await #expect(throws: ShapeModelError(role: .depthCompletion, failure: .timedOut)) { try await volume.prepare(Self.capture.request) }
    }

    @Test func aModelThatCarriesOnPastItsLimitDoesNotHoldTheEstimate() async {
        let volume = Self.capture.volume(reconstructionAct: .carriesOn, clock: ImmediateClock())
        let start = ContinuousClock.now
        await #expect(throws: ShapeModelError(role: .reconstruction, failure: .timedOut)) { try await volume.prepare(Self.capture.request) }
        #expect(ContinuousClock.now - start < .seconds(60))
    }

    // MARK: The method table

    @Test func withUsableDepthEveryOneViewMethodIsWorkedOutInTheTablesOrder() async throws {
        let result = try await Self.capture.result()
        #expect(result.methods.map(\.method) == [.depth, .fused, .scaled, .own])
        #expect(result.methods.allSatisfy { $0.mayBeChosen })
        #expect(result.chosen == .depth)
        #expect(result.refusal == nil)
        for method in [MethodName.depth, .fused, .scaled] {
            #expect(abs(try #require(result.volume(method)) / Self.domeVolume - 1) < 0.03, "\(method.rawValue)")
        }
        // At its own scale the reconstruction is four fifths of the true size.
        #expect(abs(try #require(result.volume(.own)) / (Self.domeVolume * 0.512) - 1) < 0.03)
    }

    @Test func withoutUsableDepthOnlyOwnIsWorkedOutFromTheReconstructionsSurface() async throws {
        let noSensor = try await VolumeCapture(Self.dome, hasDepthSensor: false).result()
        #expect(noSensor.methods.map(\.method) == [.own])
        #expect(noSensor.chosen == .own)
        #expect(noSensor.surface?.source == "reconstruction")
        // Readings below the highest confidence over most of the food leave coverage under 0.30.
        var lowered = DepthOptions()
        lowered.lowered = { $0.x > 430 }
        let thin = try await VolumeCapture(Self.dome, sensor: lowered).result()
        #expect(try #require(thin.depthCoverage) < 0.30)
        #expect(thin.methods.map(\.method) == [.own])
    }

    @Test(arguments: [(0.7, true), (0.700_000_1, false)])
    func ownMayBeChosenAtTheThresholdAndNotJustBelow(threshold: Double, mayBeChosen: Bool) async throws {
        let result = try await VolumeCapture(Self.dome, hasDepthSensor: false, reliability: 0.7).result(threshold: threshold)
        #expect(result.methods.map(\.mayBeChosen) == [mayBeChosen])
        #expect(result.chosen == (mayBeChosen ? .own : nil))
        #expect(result.refusal == (mayBeChosen ? nil : .noScale))
        #expect(result.ownScaleReliability == 0.7)
    }

    /// Food 1 on the left with readings; food 2 on the right, where the sensor gives none.
    static let pair = Scene(solids: [
        Solid(.box(width: 60, length: 60, height: 40), at: [-50, 0], classIndex: Scores.rice),
        Solid(.box(width: 60, length: 60, height: 40), at: [50, 0], classIndex: Scores.chicken),
    ])
    static var rightUnread: DepthOptions {
        var options = DepthOptions()
        options.removed = { $0.x > 512 && $0.x < 680 && abs($0.y - 360) < 84 }
        return options
    }

    @Test func depthTakesTheScaledImageOnlyAtFoodPixelsWithNoReading() async throws {
        let exact = try await VolumeCapture(Self.pair, sensor: Self.rightUnread).result()
        let (filled, scaled) = (try #require(exact.volume(.depth, 2)), try #require(exact.volume(.scaled, 2)))
        #expect(abs(filled / scaled - 1) < 0.01)

        // A reconstruction with a ridge on a third of food 1, which leaves the median factor as it is:
        // `scaled` grows by the ridge and `depth` still reads food 1 from the sensor.
        var ridged = Self.pair
        ridged.solids.append(Solid(.box(width: 60, length: 20, height: 20), at: [-50, 0], base: 40))
        let wrong = try await VolumeCapture(Self.pair, reconstructionScene: ridged, sensor: Self.rightUnread).result()
        #expect(abs(try #require(wrong.depthScaleFactor) - 1.25) < 1e-3)
        let (read, readBefore) = (try #require(wrong.volume(.depth, 1)), try #require(exact.volume(.depth, 1)))
        #expect(abs(read / readBefore - 1) < 1e-3)
        let (grown, grownBefore) = (try #require(wrong.volume(.scaled, 1)), try #require(exact.volume(.scaled, 1)))
        #expect(grown / grownBefore > 1.1)
    }

    @Test func scaledRecoversTheFactorAReconstructionWasShrunkBy() async throws {
        let result = try await VolumeCapture(Self.dome, ownScale: 1 / 1.25).result()
        #expect(abs(try #require(result.depthScaleFactor) - 1.25) < 1e-3)
        let (scaled, depth) = (try #require(result.volume(.scaled)), try #require(result.volume(.depth)))
        #expect(abs(scaled / depth - 1) < 0.03)
    }

    @Test func aCompletionFiveMillimetresOffTheSensorAddsNoHeightBecauseEachMethodFitsItsOwnPlane() async throws {
        let result = try await VolumeCapture(Self.dome, completionOffset: 5).result()
        let (fused, depth) = (try #require(result.volume(.fused)), try #require(result.volume(.depth)))
        // The offset moves each point along its ray, which widens the dome by about 1.5 % each way; a
        // plane shared with depth would instead add 5 mm to every height, about 19 %.
        #expect(abs(fused / depth - 1) < 0.04)
    }

    @Test func withNoReconstructionDepthGivesNoPointWhereThereIsNoReading() async throws {
        let result = try await VolumeCapture(Self.pair, sensor: Self.rightUnread).result(withReconstruction: false)
        #expect(result.methods.map(\.method) == [.depth, .fused])
        #expect(result.volume(.depth, 1) != nil)
        #expect(result.volume(.depth, 2) == nil)
        #expect(result.depthScaleFactor == nil && result.ownScale == nil && result.ownScaleReliability == nil)

        let noSurface = try await VolumeCapture(Self.dome, hasDepthSensor: false).result(withReconstruction: false)
        #expect(noSurface.refusal == .noSurface)
    }

    // MARK: Refusals

    @Test func noSurfaceCarriesTheCoverageAndNothingMeasured() async throws {
        let result = try await VolumeCapture(Self.dome, hasDepthSensor: false).result(withReconstruction: false)
        #expect(result.refusal == .noSurface)
        #expect(result.chosen == nil && result.surface == nil && result.methods.isEmpty)
        #expect(try #require(result.depthCoverage) > 0.99)
        #expect(result.order == .default)
    }

    @Test func anUnevenSurfaceIsRefusedWithItsFactsBeforeAnyScale() async throws {
        var capture = VolumeCapture(Self.dome, reliability: 0.4)
        // Depth at the mask's size, each background reading moved 25 mm nearer or farther in turn.
        let renderer = SceneRenderer(scene: Self.dome, camera: .down())
        var depth = renderer.depthMap(size: SceneRenderer.maskSize)
        for index in depth.millimetres.indices where Int(capture.request.top.mask.classes[index]) == FoodList.background {
            depth.millimetres[index] += (index % 480 + index / 480).isMultiple(of: 2) ? 25 : -25
        }
        capture.request.top.depth = depth
        // With only `own`, which may not be chosen, the surface is still refused first.
        let ownOnly = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: [.method(.own)], bounds: [:], setByUser: false)])
        let result = try await capture.result(order: ownOnly)
        #expect(result.refusal == .unevenSurface)
        #expect(abs(try #require(result.surface?.residual) - 25) < 0.5)
        #expect(result.surface?.source == "depth")
        #expect(result.methods.isEmpty && result.chosen == nil)
        #expect(result.ownScaleReliability == 0.4)
    }

    @Test func noScaleCarriesTheMethodsWorkedOut() async throws {
        let result = try await VolumeCapture(Self.dome, hasDepthSensor: false, reliability: 0.4).result()
        #expect(result.refusal == .noScale)
        #expect(result.chosen == nil)
        #expect(result.methods.map(\.method) == [.own])
        #expect(result.methods.first?.volumes.isEmpty == false)
        #expect(result.surface?.kind == .resting)
        #expect(result.ownScale != nil)
    }

    @Test func noVolumeWhenNoFoodHasAVolumeByTheChosenMethod() async throws {
        // In the reconstruction the dome is gone and a frame 5 mm high stands where the ring is, so
        // every food pixel lies below the resting surface and counts nothing.
        let frame = Scene(solids: [
            Solid(.box(width: 65, length: 220, height: 5), at: [-77.5, 0]), Solid(.box(width: 65, length: 220, height: 5), at: [77.5, 0]),
            Solid(.box(width: 90, length: 65, height: 5), at: [0, -77.5]), Solid(.box(width: 90, length: 65, height: 5), at: [0, 77.5]),
        ])
        let result = try await VolumeCapture(Self.dome, reconstructionScene: frame, hasDepthSensor: false).result()
        #expect(result.refusal == .noVolume)
        #expect(result.chosen == nil)
        #expect(result.methods == [MethodVolumes(method: .own, volumes: [:], mayBeChosen: true)])
        #expect(result.surface?.source == "reconstruction")
    }

    // MARK: The order

    /// One more row: the reconstruction at five fourths of its own scale.
    static let trial = MethodRow(name: MethodName("trial")) { inputs in
        guard let image = inputs.reconstructionImage, let plane = inputs.reconstructionPlane else { return nil }
        return MethodRow.SetUp(depth: image.scaled(by: 1.25), plane: plane.scaled(by: 1.25), mayBeChosen: true)
    }

    @Test func aMethodOutsideTheTableIsRecordedAndChosenOnlyThroughTheOrder() async throws {
        let rows = MethodRow.table + [Self.trial]
        let usable = try await Self.capture.result(rows: rows)
        #expect(usable.methods.map(\.method) == [.depth, .fused, .scaled, .own, MethodName("trial")])
        #expect(usable.chosen == .depth)
        #expect(abs(try #require(usable.volume(MethodName("trial"))) / Self.domeVolume - 1) < 0.03)

        let unreliable = try await VolumeCapture(Self.dome, hasDepthSensor: false, reliability: 0.4).result(rows: rows)
        #expect(unreliable.methods.map(\.method) == [.own, MethodName("trial")])
        #expect(unreliable.refusal == .noScale)

        let users = try await VolumeCapture(Self.dome, userOrder: [MethodName("trial")]).result(rows: rows)
        #expect(users.chosen == MethodName("trial"))
        #expect(users.order.setByUser)
        #expect(users.order.entries.first == .method(MethodName("trial")))
    }

    @Test func aBlendTakesItsFactsFromTheFirstMethodItNames() async throws {
        let step = Scene(solids: [
            Solid(.box(width: 40, length: 60, height: 40), at: [-20, 0], classIndex: Scores.rice),
            Solid(.box(width: 40, length: 60, height: 20), at: [20, 0], classIndex: Scores.chicken),
        ])
        let blend = OrderEntry.blend(MethodName("depth+fused"), weights: [BlendWeight(method: .depth, weight: 1), BlendWeight(method: .fused, weight: 1)])
        let order = EstimateOrder(version: "test", paths: [.oneView: PathOrder(entries: [blend, .method(.depth)], bounds: [:], setByUser: false)])
        let capture = VolumeCapture(step)
        let blended = try await capture.result(order: order)
        let depth = try await capture.result()
        #expect(blended.chosen == MethodName("depth+fused"))
        #expect(blended.order.entries.first == blend)
        #expect(depth.chosen == .depth)
        #expect(blended.heightSteps > 0)
        #expect(blended.heightSteps == depth.heightSteps)
        #expect(blended.scaleAtSurface == depth.scaleAtSurface)
    }

    // MARK: Facts and replay

    @Test func theChosenMethodsFactsAreFilled() async throws {
        let result = try await Self.capture.result()
        #expect(abs(try #require(result.scaleAtSurface) - 350.0 / 720) < 1e-3)
        #expect(abs(try #require(result.ownScale) - 0.8 * 350 / 720) < 1e-3)
        #expect(result.ownScaleReliability == 1)
        #expect(try #require(result.depthCoverage) > 0.99)
        #expect(result.surface?.kind == .resting && result.surface?.source == "depth")
        #expect(try #require(result.surface?.residual) < 0.1)
        #expect(result.heightSteps == 0)
        #expect(result.stereoPoints == nil)
        #expect(result.foodNotes.isEmpty)
    }

    @Test func aLiquidIsNotedMeasuredOrLeftOutByTheChosenMethod() async throws {
        let masked = Scene(solids: [
            Solid(.hemisphere(radius: 30), at: [-60, 0], classIndex: Scores.rice),
            Solid(.cylinder(radius: 30, height: 50), at: [60, 0], classIndex: Scores.water),
            Solid(.cylinder(radius: 25, height: 1), at: [0, 80], classIndex: Scores.milk),
        ])
        // No depth image has a distance over the milk, so no method gives it a surface (4.7).
        let unseen: (PixelPoint) -> Bool = { hypot($0.x - 480, $0.y - 360 - 720.0 * 80 / 350) < 60 }
        var sensor = DepthOptions()
        sensor.removed = unseen
        var capture = VolumeCapture(masked, sensor: sensor)
        let renderer = SceneRenderer(scene: masked, camera: .down())
        capture.reconstruction.depth = renderer.depthImage(DepthOptions(scale: 0.8, removed: unseen), lens: VolumeCapture.modelLens)
        capture.completion = renderer.depthImage(DepthOptions(removed: unseen), lens: VolumeCapture.modelLens)
        let result = try await capture.result()
        #expect(result.chosen == .depth)
        // Rice is 1, water 2 and milk 3.
        #expect(result.foodNotes == [2: .liquidMeasured, 3: .liquidLeftOut])
        #expect(result.volume(.depth, 2) != nil && result.volume(.depth, 3) == nil)
    }

    @Test func measureTwiceGivesByteEqualResultsAndReadsNoPhotoPixels() async throws {
        var capture = Self.capture
        capture.request.top.photo = Data([0xDE, 0xAD, 0xBE, 0xEF])
        let volume = capture.volume()
        let output = try await volume.prepare(capture.request)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = try encoder.encode(volume.measure(capture.request, output))
        let second = try encoder.encode(capture.volume().measure(capture.request, output))
        #expect(first == second)
        #expect(try JSONDecoder().decode(VolumeResult.self, from: first).chosen == .depth)
    }
}
