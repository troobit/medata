import Foundation
@testable import Medata
import Testing

/// A press of Settings' Export row, through `ExportAction`, which the row runs (records 12.6, 12.8).
@MainActor
struct ExportActionTests {
    private struct BuildFailed: Error {}
    private let archive = URL(filePath: "/tmp/export/medata-export-20261219-101500.zip")

    @Test func theRowIsBuildingWhileTheBuildRunsAndASecondPressDoesNothing() async {
        let action = ExportAction()
        var buildingDuringBuild = false
        var builds = 0
        await action.run({
            buildingDuringBuild = action.isBuilding
            builds += 1
            await action.run({
                builds += 1
                return archive
            }, share: { _ in })
            return archive
        }, share: { _ in })

        #expect(buildingDuringBuild)
        #expect(builds == 1)
        #expect(!action.isBuilding)
    }

    @Test func aBuiltArchiveIsShared() async {
        let action = ExportAction()
        var shared: [URL] = []
        await action.run({ archive }, share: { shared.append($0) })

        #expect(shared == [archive])
        #expect(!action.failed)
    }

    @Test func aBuildThatThrowsSharesNothingAndSaysExportFailedUntilTheNextPress() async {
        let action = ExportAction()
        var shared: [URL] = []
        await action.run({ throw BuildFailed() }, share: { shared.append($0) })

        #expect(shared.isEmpty)
        #expect(action.failed && !action.isBuilding)

        await action.run({ archive }, share: { shared.append($0) })
        #expect(!action.failed && shared == [archive])
    }
}
