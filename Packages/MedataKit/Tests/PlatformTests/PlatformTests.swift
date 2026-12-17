import Testing
@testable import Platform

@Test func configurationIsDebugOrRelease() {
    #expect(["Debug", "Release"].contains(BuildInfo.configuration))
}
