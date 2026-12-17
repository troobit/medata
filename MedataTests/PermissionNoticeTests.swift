@testable import Medata
import Platform
import Testing

@MainActor struct PermissionNoticeTests {
    private func content(_ state: PermissionState, hasData: Bool) -> PermissionNotice.Content? {
        PermissionNotice(state: state, hasData: hasData, denied: "Camera access denied").content
    }

    @Test(arguments: [true, false])
    func deniedShowsTheStateWithOpenSettings(hasData: Bool) {
        #expect(content(.denied, hasData: hasData) == .init(text: "Camera access denied", opensSettings: true))
        #expect(PermissionNotice.openSettingsLabel == "Open Settings")
    }

    @Test func undeterminedWithNoDataSaysNoneWasReceivedAndClaimsNothing() throws {
        let content = try #require(content(.undetermined, hasData: false))
        #expect(content == .init(text: "No data received", opensSettings: false))
        #expect(!content.text.localizedCaseInsensitiveContains("granted"))
        #expect(!content.text.localizedCaseInsensitiveContains("denied"))
    }

    @Test func undeterminedWithDataShowsNothing() {
        #expect(content(.undetermined, hasData: true) == nil)
    }

    @Test(arguments: [true, false])
    func grantedShowsNothing(hasData: Bool) {
        #expect(content(.granted, hasData: hasData) == nil)
    }
}
