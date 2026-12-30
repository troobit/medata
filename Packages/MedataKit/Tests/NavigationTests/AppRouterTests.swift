import Navigation
import Testing

/// One test per row of the `open` table (platform design, Navigation module), then the rules beside it.
@MainActor
struct AppRouterTests {
    // MARK: The open table, row by row

    @Test func emptySurfacesPresentTheDestination() {
        let router = AppRouter()
        router.open(.capture)
        #expect(router.surfaces == [.capture])

        let entry = AppRouter()
        entry.open(.entry(.insulin))
        #expect(entry.surfaces == [.entry(.insulin)])
        #expect(entry.tab == .home)
    }

    @Test func theSameSurfaceInTheSameModeChangesNothing() {
        let router = AppRouter()
        router.open(.entry(.insulin))
        router.present(pageSheet: "Working")
        router.open(.entry(.insulin))
        #expect(router.surfaces == [.entry(.insulin), .pageSheet("Working")])
        #expect(router.dismissing == nil)

        let capture = AppRouter()
        capture.open(.capture)
        capture.setHoldsWork(true, for: .capture)
        capture.open(.capture)
        capture.didDismiss(.capture)
        #expect(capture.surfaces.isEmpty, "a repeated link left nothing to open when capture closed")
    }

    @Test func aSurfaceHoldingWorkDefersTheDestinationUntilItCloses() {
        let router = AppRouter()
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.open(.graph)
        #expect(router.pending == .graph)
        router.open(.entry(.glucose))
        #expect(router.pending == .entry(.glucose))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)

        router.didDismiss(.capture)
        #expect(router.surfaces == [.entry(.glucose)], "the most recent link opens")
        #expect(router.pending == nil)
        #expect(router.tab == .home)
    }

    @Test func aDeferredDestinationIsTriedAgainEachTimeASurfaceCloses() {
        let router = AppRouter()
        router.open(.entry(.intake))
        router.present(pageSheet: "PresetEditor")
        router.setHoldsWork(true, for: .pageSheet("PresetEditor"))
        router.open(.capture)
        #expect(router.dismissing == nil)

        router.didDismiss(.pageSheet("PresetEditor"))
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.dismissing == .entry(.intake), "nothing holds work now, so the next surface is asked to close")

        router.didDismiss(.entry(.intake))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)
    }

    @Test func withNoWorkHeldTheSurfacesCloseAndTheDestinationOpens() {
        let router = AppRouter()
        router.open(.entry(.intake))
        router.present(pageSheet: "PresetEditor")
        router.open(.capture)
        #expect(router.surfaces == [.entry(.intake), .pageSheet("PresetEditor")])
        #expect(router.dismissing == .pageSheet("PresetEditor"))

        router.didDismiss(.pageSheet("PresetEditor"))
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.dismissing == .entry(.intake))

        router.didDismiss(.entry(.intake))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == nil)
    }

    // MARK: Speak, under each row (voice 10.3)

    @Test func speakPresentsTheEntrySurfaceListening() {
        let router = AppRouter()
        router.open(.speak)
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.listens)
        #expect(router.takeListens())
        #expect(!router.listens)
        #expect(!router.takeListens(), "it starts the microphone once")
    }

    @Test func speakOverTheEntrySurfaceListensThere() {
        let router = AppRouter()
        router.open(.entry(.intake))
        #expect(!router.listens)
        router.open(.speak)
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.dismissing == nil)
        #expect(router.listens)
    }

    @Test func speakWaitsForASurfaceThatHoldsWork() {
        let router = AppRouter()
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.open(.speak)
        #expect(router.pending == .speak)
        #expect(!router.listens)
        router.didDismiss(.capture)
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.listens)
    }

    @Test func speakClosesWhatHoldsNoWorkFirst() {
        let router = AppRouter()
        router.open(.entry(.insulin))
        router.open(.speak)
        #expect(router.dismissing == .entry(.insulin))
        #expect(!router.listens)
        router.didDismiss(.entry(.insulin))
        #expect(router.surfaces == [.entry(.intake)])
        #expect(router.listens)
    }

    /// A sheet opened later by hand must not find the microphone on.
    @Test func aSheetThatClosesTakesItsListeningWithIt() {
        let router = AppRouter()
        router.open(.speak)
        router.didDismiss(.entry(.intake))
        #expect(!router.listens)
        router.open(.entry(.intake))
        #expect(!router.listens)
    }

    // MARK: Beside the table

    @Test func startsAtHomeWithNothingPresented() {
        // `AppTab` has no Capture case, so `tab` can never be Capture.
        let router = AppRouter()
        #expect(router.tab == .home)
        #expect(router.surfaces.isEmpty)
        #expect(router.dismissing == nil)
    }

    @Test func selectChangesTheTab() {
        let router = AppRouter()
        router.select(.records)
        #expect(router.tab == .records)
    }

    @Test func graphSelectsTheGraphTabAndPresentsNothing() {
        let router = AppRouter()
        router.select(.settings)
        router.open(.graph)
        #expect(router.tab == .graph)
        #expect(router.surfaces.isEmpty)

        let fromCapture = AppRouter()
        fromCapture.open(.capture)
        fromCapture.open(.graph)
        #expect(fromCapture.tab == .home, "the tab changes only once capture has closed")
        fromCapture.didDismiss(.capture)
        #expect(fromCapture.tab == .graph)
        #expect(fromCapture.surfaces.isEmpty)
    }

    @Test func onlyDidDismissRemovesASurface() {
        let router = AppRouter()
        router.open(.capture)
        router.present(pageSheet: "MealReview")
        let presented: [Surface] = [.capture, .pageSheet("MealReview")]

        router.open(.graph)
        router.open(.entry(.insulin))
        router.select(.records)
        router.setHoldsWork(true, for: .capture)
        router.setHoldsWork(false, for: .capture)
        router.setEntryMode(.glucose)
        router.present(pageSheet: "ChangeFood")
        #expect(Array(router.surfaces.prefix(2)) == presented)

        router.didDismiss(.pageSheet("ChangeFood"))
        #expect(router.surfaces == presented)
        router.didDismiss(.pageSheet("MealReview"))
        #expect(router.surfaces == [.capture])
    }

    @Test func surfacesCloseTopDownOnePerDidDismiss() {
        let router = AppRouter()
        router.open(.capture)
        router.present(pageSheet: "MealReview")
        router.present(pageSheet: "ChangeFood")
        router.open(.graph)

        #expect(router.dismissing == .pageSheet("ChangeFood"))
        router.didDismiss(.pageSheet("ChangeFood"))
        #expect(router.surfaces == [.capture, .pageSheet("MealReview")])
        #expect(router.dismissing == .pageSheet("MealReview"))
        router.didDismiss(.pageSheet("MealReview"))
        #expect(router.surfaces == [.capture])
        #expect(router.dismissing == .capture)
        router.didDismiss(.capture)
        #expect(router.surfaces.isEmpty)
        #expect(router.dismissing == nil)
        #expect(router.tab == .graph)
    }

    @Test func holdsWorkIsOfAPresentedSurfaceInItsPresentMode() {
        let router = AppRouter()
        router.setHoldsWork(true, for: .entry(.insulin))
        #expect(!router.holdsWork(.entry(.insulin)), "nothing is presented")
        router.open(.entry(.insulin))
        #expect(!router.holdsWork(.entry(.insulin)))
        router.setHoldsWork(true, for: .entry(.insulin))
        #expect(router.holdsWork(.entry(.insulin)))
        #expect(!router.holdsWork(.entry(.glucose)))
        router.didDismiss(.entry(.insulin))
        #expect(!router.holdsWork(.entry(.insulin)))
    }

    @Test func removingASurfaceClearsItsHoldsWorkFlag() {
        let router = AppRouter()
        router.open(.capture)
        router.setHoldsWork(true, for: .capture)
        router.didDismiss(.capture)

        router.open(.capture)
        router.open(.entry(.insulin))
        #expect(router.dismissing == .capture, "the new capture surface holds no work")
    }

    @Test func setEntryModeChangesTheModeALinkIsComparedWith() {
        let router = AppRouter()
        router.open(.entry(.intake))
        router.setEntryMode(.insulin)
        #expect(router.surfaces == [.entry(.insulin)])

        router.open(.entry(.insulin))
        #expect(router.dismissing == nil)
        router.open(.entry(.intake))
        #expect(router.dismissing == .entry(.insulin))
    }

    @Test func setEntryModeDuringACloseKeepsTheCloseOnTheEntrySurface() {
        let router = AppRouter()
        router.open(.entry(.intake))
        router.open(.capture)
        #expect(router.dismissing == .entry(.intake))

        router.setEntryMode(.insulin)
        #expect(router.dismissing == .entry(.insulin))
        router.didDismiss(.entry(.insulin))
        #expect(router.dismissing == nil)
        #expect(router.surfaces == [.capture])
    }

    @Test func setEntryModeKeepsTheHoldsWorkFlag() {
        let router = AppRouter()
        router.open(.entry(.carbohydrate))
        router.setHoldsWork(true, for: .entry(.carbohydrate))
        router.setEntryMode(.insulin)
        router.open(.capture)
        #expect(router.dismissing == nil)
    }

    @Test func didDismissOfASurfaceNotPresentedChangesNothing() {
        let router = AppRouter()
        router.open(.capture)
        router.didDismiss(.entry(.insulin))
        #expect(router.surfaces == [.capture])
    }

    @Test func aPageSheetAlreadyPresentedIsNotAddedTwice() {
        let router = AppRouter()
        router.present(pageSheet: "GraphOptions")
        router.present(pageSheet: "GraphOptions")
        #expect(router.surfaces == [.pageSheet("GraphOptions")])
    }
}
