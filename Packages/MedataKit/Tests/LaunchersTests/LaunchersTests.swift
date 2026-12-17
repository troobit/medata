import AppIntents
import Navigation
import Testing
@testable import Launchers

@Test func captureMapsToTheCaptureSurface() {
    #expect(Launcher.capture.destination == .capture)
    #expect(CaptureIntent.destination == .capture)
}

@Test func logDoseMapsToInsulinEntry() {
    #expect(Launcher.logDose.destination == .entry(.insulin))
    #expect(LogDoseIntent.destination == .entry(.insulin))
}

@Test func logCarbsMapsToThePresetList() {
    #expect(LogCarbsIntent.destination == .entry(.intake))
}

@Test func aQuickActionIsNamedByItsLauncher() {
    #expect(Launcher(rawValue: "capture") == .capture)
    #expect(Launcher(rawValue: "logDose") == .logDose)
    #expect(Launcher(rawValue: "logCarbs") == nil)
}

@Test func everyIntentRunsInTheAppInTheForeground() {
    #expect(CaptureIntent.supportedModes == .foreground)
    #expect(LogDoseIntent.supportedModes == .foreground)
    #expect(LogCarbsIntent.supportedModes == .foreground)
    if #available(iOS 27.0, macOS 27.0, *) {
        #expect(CaptureIntent.allowedExecutionTargets == .main)
        #expect(LogDoseIntent.allowedExecutionTargets == .main)
        #expect(LogCarbsIntent.allowedExecutionTargets == .main)
    }
}

@Test func onlyTheTwoLaunchersAreOfferedToTheUser() {
    #expect(CaptureIntent.isDiscoverable)
    #expect(LogDoseIntent.isDiscoverable)
    #expect(!LogCarbsIntent.isDiscoverable)
}
