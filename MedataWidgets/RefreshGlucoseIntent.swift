import AppIntents

/// The glucose widgets' refresh control (glucose 11.6). It runs in the extension and returns at
/// once; the system then builds the timeline again, which reads the snapshot the app wrote at its
/// last store. Used only by the widgets, so it is not offered to Shortcuts or Spotlight.
nonisolated struct RefreshGlucoseIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh glucose"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}
