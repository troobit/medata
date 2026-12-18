@testable import Medata
import Platform
import Testing

/// What `PermissionNotice` shows for each permission state (platform 3.6, 3.7).
@MainActor
struct PermissionNoticeTests {
    @Test(arguments: [false, true])
    func deniedShowsTheFeaturesLineWithOpenSettings(receivedData: Bool) {
        let notice = PermissionNotice.notice(for: .denied, receivedData: receivedData, deniedLine: "Camera access denied")

        #expect(notice == PermissionNotice.Notice(line: "Camera access denied", opensSettings: true))
        #expect(PermissionNotice.openSettingsLabel == "Open Settings")
    }

    @Test func undeterminedWithNoDataSaysNoneWasReceivedAndClaimsNothing() throws {
        let notice = try #require(
            PermissionNotice.notice(for: .undetermined, receivedData: false, deniedLine: "Bluetooth access denied")
        )

        #expect(notice.line == "No data received")
        #expect(!notice.opensSettings)
        for claim in ["access", "denied", "granted", "allowed", "permission"] {
            #expect(!notice.line.lowercased().contains(claim), "no claim about access: \(claim)")
        }
    }

    @Test(arguments: [(PermissionState.granted, false), (.granted, true), (.undetermined, true)])
    func showsNothingOtherwise(state: PermissionState, receivedData: Bool) {
        #expect(PermissionNotice.notice(for: state, receivedData: receivedData, deniedLine: "Camera access denied") == nil)
    }
}
