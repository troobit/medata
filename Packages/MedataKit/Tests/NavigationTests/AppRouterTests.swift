import Testing

@testable import Navigation

@MainActor @Suite struct AppRouterTests {
    let router = AppRouter()

    // MARK: The rows of the design's `open` table

    @Test func openWithNothingPresentedPresentsTheDestination() {
        router.open(.capture)
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)
    }

    @Test func openTheSurfaceAlreadyPresentedInTheSameModeChangesNothing() {
        router.open(.entry(.insulin))
        router.open(.entry(.insulin))
        #expect(router.surfaces == [.entry(.insulin)])
        #expect(router.dismissing == nil)
        #expect(router.pending == nil)

        router.present(pageSheet: "Working")
        router.setHoldsWork(true, for: .pageSheet("Working"))
        router.open(.entry(.insulin))
        #expect(router.surfaces == [.entry(.insulin), .pageSheet("Working")])
        #expect(router.pending == nil)
    }

    @Test func openBehindASurfaceThatHoldsWorkWaitsForItToClose() {
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.open(.entry(.insulin))
        router.open(.entry(.glucose))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)

        router.didDismiss(.capture)
        #expect(router.surfaces == [.entry(.glucose)])
    }

    @Test func aWaitingDestinationIsTriedAgainEachTimeASurfaceCloses() {
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.present(pageSheet: "ChangeFood")
        router.open(.graph)

        router.didDismiss(.pageSheet("ChangeFood"))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)
        #expect(router.tab == .home)

        router.didDismiss(.capture)
        #expect(router.surfaces.isEmpty)
        #expect(router.tab == .graph)
    }

    @Test func openOverSurfacesThatHoldNothingClosesThemTopDownThenPresents() {
        router.open(.capture)
        router.present(pageSheet: "ChangeFood")
        router.open(.entry(.glucose))
        #expect(router.surfaces == [.capture, .pageSheet("ChangeFood")])
        #expect(router.dismissing == .pageSheet("ChangeFood"))

        router.didDismiss(.pageSheet("ChangeFood"))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == .capture)

        router.didDismiss(.capture)
        #expect(router.surfaces == [.entry(.glucose)])
        #expect(router.dismissing == nil)
    }

    // MARK: Other rules

    @Test func tabStartsAtHomeAndCaptureNeverChangesIt() {
        #expect(router.tab == .home)
        router.select(.records)
        router.open(.capture)
        #expect(router.tab == .records)
        router.didDismiss(.capture)
        #expect(router.tab == .records)
    }

    @Test func aDestinationOpenedFromAColdStartPresentsOverHome() {
        router.open(.entry(.intake))
        #expect(router.tab == .home)
        #expect(router.surfaces == [.entry(.intake)])
    }

    @Test func openGraphSelectsGraphAndPresentsNothing() {
        router.open(.graph)
        #expect(router.tab == .graph)
        #expect(router.surfaces.isEmpty)
    }

    @Test func anotherModeOfTheEntrySheetIsADifferentDestination() {
        router.open(.entry(.insulin))
        router.open(.entry(.glucose))
        #expect(router.dismissing == .entry(.insulin))
        router.didDismiss(.entry(.insulin))
        #expect(router.surfaces == [.entry(.glucose)])
    }

    @Test func onlyDidDismissRemovesASurface() {
        router.open(.capture)
        router.select(.settings)
        router.present(pageSheet: "ChangeFood")
        router.setHoldsWork(true, for: .capture)
        router.setHoldsWork(false, for: .capture)
        router.open(.graph)
        router.open(.entry(.activity))
        #expect(router.surfaces == [.capture, .pageSheet("ChangeFood")])

        router.didDismiss(.pageSheet("Other"))
        #expect(router.surfaces == [.capture, .pageSheet("ChangeFood")])
    }

    @Test func removingASurfaceClearsItsHoldsWorkFlag() {
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.didDismiss(.capture)

        router.open(.capture)
        router.open(.entry(.insulin))
        #expect(router.dismissing == .capture)
    }

    @Test func setEntryModeChangesTheModeALinkIsComparedAgainst() {
        router.open(.entry(.insulin))
        router.setHoldsWork(true, for: .entry(.insulin))
        router.setEntryMode(.glucose)
        #expect(router.surfaces == [.entry(.glucose)])

        router.open(.entry(.glucose))
        #expect(router.pending == nil)

        // The sheet still holds its work in the new mode, so the old mode's link waits.
        router.open(.entry(.insulin))
        #expect(router.dismissing == nil)
        router.didDismiss(.entry(.glucose))
        #expect(router.surfaces == [.entry(.insulin)])
    }
}
