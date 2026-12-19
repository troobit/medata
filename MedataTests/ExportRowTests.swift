import Foundation
@testable import Medata
import Testing

/// A press of Settings' Export row (records 12.6–12.8), through `ExportAction`, which the row runs.
@MainActor
struct ExportRowTests {
    private struct BuildFailed: Error {}
    private let archive = URL(filePath: "/tmp/export/medata-export-20261219-101500.zip")

    @Test func theRowShowsThatTheArchiveIsBeingBuiltAndASecondPressBuildsNothing() async {
        let action = ExportAction()
        var buildingDuringBuild = false
        var builds = 0
        await action.run {
            buildingDuringBuild = action.isBuilding
            builds += 1
            await action.run {
                builds += 1
                return archive
            }
            return archive
        }

        #expect(buildingDuringBuild)
        #expect(builds == 1)
        #expect(!action.isBuilding)
    }

    @Test func aBuiltArchiveIsSharedAndRemovedOnceWhenTheShareEnds() async {
        let action = ExportAction()
        await action.run { archive }
        #expect(action.archive == archive)
        #expect(!action.failed)

        var removed: [URL] = []
        // The share sheet reports its end, and so does the sheet that held it.
        action.shareEnded { removed.append($0) }
        action.shareEnded { removed.append($0) }

        #expect(removed == [archive])
        #expect(action.archive == nil)
    }

    @Test func aBuildThatThrowsSaysSoUntilTheNextPress() async {
        let action = ExportAction()
        await action.run { throw BuildFailed() }
        #expect(action.failed)
        #expect(action.archive == nil)
        #expect(!action.isBuilding)

        await action.run { archive }
        #expect(!action.failed)
    }
}
