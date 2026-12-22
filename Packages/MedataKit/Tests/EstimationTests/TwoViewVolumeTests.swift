import Foundation
import Testing
@testable import Estimation

/// `StandardVolume` with two photos: the `card` and `stereo` rows, the points placed, `noCard`, and
/// the oblique carve as the step reports it (4.5, 4.6, 4.10, 4.15, 4.21, 6.2, 7.1).
struct TwoViewVolumeTests {
    /// A dome of rice with a card on the table beside it.
    static let dome = Scene(solids: StandardVolumeTests.dome.solids, card: Card(at: [0, 85]))
    static let domeVolume = StandardVolumeTests.domeVolume
    static let twenty = TwoViewCapture.points(20, of: dome)

    // MARK: Scale

    @Test func cardRecoversTheFactorAReconstructionWasShrunkBy() async throws {
        let result = try await TwoViewCapture(Self.dome, ownScale: 1 / 1.25).result()
        #expect(result.methods.map(\.method) == [.card, .own])
        #expect(result.chosen == .card)
        // The carve trims the dome a little where its edge meets the table.
        let card = try #require(result.volume(.card))
        #expect(abs(card / Self.domeVolume - 1) < 0.03, "\(card) cm³")
        #expect(abs(try #require(result.scaleAtSurface) - 350.0 / 720) < 1e-3)
    }

    @Test func stereoRecoversTheFactorFromTwentyPointsAndIsNotWorkedOutFromNineteen() async throws {
        let plain = Scene(solids: Self.dome.solids)
        let twenty = try await TwoViewCapture(plain, ownScale: 1 / 1.25, stereo: TwoViewCapture.points(20, of: plain)).result()
        #expect(twenty.methods.map(\.method) == [.stereo, .own])
        #expect(twenty.stereoPoints == 20)
        let stereo = try #require(twenty.volume(.stereo))
        #expect(abs(stereo / Self.domeVolume - 1) < 0.03, "\(stereo) cm³")

        let nineteen = try await TwoViewCapture(plain, ownScale: 1 / 1.25, stereo: TwoViewCapture.points(19, of: plain)).result()
        #expect(nineteen.methods.map(\.method) == [.own])
        #expect(nineteen.stereoPoints == 19)
    }

    // MARK: The method table in 2-view

    @Test func withDepthACardAndTwentyPointsEveryMethodIsWorkedOutInTheTablesOrder() async throws {
        let result = try await TwoViewCapture(Self.dome, hasDepthSensor: true, stereo: Self.twenty).result()
        #expect(result.methods.map(\.method) == [.depth, .fused, .scaled, .card, .stereo, .own])
        #expect(result.methods.allSatisfy { $0.mayBeChosen })
        #expect(result.chosen == .depth)
        #expect(result.stereoPoints == 20)
    }

    @Test func withoutDepthTheCardAndThePointsGiveTheirRows() async throws {
        let result = try await TwoViewCapture(Self.dome, stereo: Self.twenty).result()
        #expect(result.methods.map(\.method) == [.card, .stereo, .own])
        #expect(result.chosen == .card)
    }

    @Test func aCardThatFailsItsChecksGivesNoRow() async throws {
        var capture = TwoViewCapture(Self.dome)
        capture.capture.request.card = CardPoseTests.rectangle(long: 85.60, short: 85.60)
        let result = try await capture.result()
        #expect(result.methods.map(\.method) == [.own])
    }

    @Test func neitherCardNorStereoIsWorkedOutWithNoReconstruction() async throws {
        let result = try await TwoViewCapture(Self.dome, hasDepthSensor: true, stereo: Self.twenty).result(withReconstruction: false)
        #expect(result.methods.map(\.method) == [.depth, .fused])
        #expect(result.stereoPoints == 20)
    }

    @Test func noCardWhenNoEntryOfTheOrderMayBeChosenIn2View() async throws {
        let result = try await TwoViewCapture(Scene(solids: Self.dome.solids), reliability: 0.4).result()
        #expect(result.refusal == .noCard)
        #expect(result.chosen == nil)
        #expect(result.methods.map(\.method) == [.own])
        #expect(result.methods.first?.mayBeChosen == false)
        #expect(result.stereoPoints == nil)
    }

    // MARK: The carve as the step reports it

    /// Rice on the left and chicken on the right.
    static let pair = StandardVolumeTests.pair
    static var obliqueMask: FoodMask {
        SceneRenderer(scene: pair, camera: .oblique()).mask(size: SceneRenderer.maskSize)
    }

    @Test func aFoodAbsentFromTheObliqueMaskKeepsItsOneViewVolumeAndIsNoted() async throws {
        let mask = Self.obliqueMask.with { _, _, food in food == Scores.chicken ? FoodList.background : food }
        let twoView = try await TwoViewCapture(Self.pair, obliqueMask: mask).result()
        var single = TwoViewCapture(Self.pair).capture
        single.request.path = .oneView
        single.request.oblique = nil
        let oneView = try await single.result()
        #expect(twoView.volume(.own, 2) == oneView.volume(.own, 2))
        let (carved, whole) = (try #require(twoView.volume(.own, 1)), try #require(oneView.volume(.own, 1)))
        #expect(carved < whole)
        #expect(twoView.foodNotes == [2: .topDownOnly])
        #expect(StandardConfidence.view(path: .twoView, notes: twoView.foodNotes) == 0.75)
    }

    @Test func everyFoodInBothPhotosHasNoNoteAndAFullViewFactor() async throws {
        let result = try await TwoViewCapture(Self.pair).result()
        #expect(result.foodNotes.isEmpty)
        #expect(StandardConfidence.view(path: .twoView, notes: result.foodNotes) == 1.00)
    }

    @Test func aFoodOnlyInTheObliqueMaskHasNoRow() async throws {
        // Pasta where the table shows below the two boxes in the oblique photo.
        let mask = Self.obliqueMask.with { _, y, food in y > 300 && food == FoodList.background ? Scores.pasta : food }
        let result = try await TwoViewCapture(Self.pair, obliqueMask: mask).result()
        #expect(result.methods.allSatisfy { Set($0.volumes.keys).isSubset(of: [1, 2]) })
        #expect(result.foodNotes.isEmpty)
    }
}
