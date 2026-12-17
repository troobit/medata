import Foundation
import Testing
@testable import Platform

@Test func eachFieldRendersAsKeyAndValue() {
    let id = UUID()

    #expect(LogField.id(id).rendered == "id=\(id.uuidString)")
    #expect(LogField.count(3).rendered == "count=3")
    #expect(LogField.ms(250).rendered == "ms=250")
    #expect(LogField.flag(true).rendered == "flag=true")
    #expect(LogField.code("E42").rendered == "code=E42")
}

@Test func lineIsTheEventFollowedByItsFields() {
    #expect(Log.line("saved", [.count(2), .ms(14)]) == "event=saved count=2 ms=14")
    #expect(Log.line("opened", []) == "event=opened")
}

@Test func launchLineHasStampConfigurationModelSourceAndDeveloperMode() {
    let line = Log.line("launch", Log.launchFields(modelSource: .stub, developerMode: true))

    #expect(line == "event=launch code=\(BuildInfo.stamp) code=\(BuildInfo.configuration) code=stub flag=true")
}

@Test func launchLineNamesBundledModelsAndDeveloperModeOff() {
    let line = Log.line("launch", Log.launchFields(modelSource: .model, developerMode: false))

    #expect(line.hasSuffix(" code=model flag=false"))
}
