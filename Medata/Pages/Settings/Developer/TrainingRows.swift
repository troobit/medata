import SwiftUI
import Training

/// Training's rows beside the size of what developer mode collected: the count and size of each
/// kind (training 9.3). They show with the switch on or off, as that size does.
struct TrainingRows: View {
    struct Collected: Identifiable {
        let kind: CollectedKind
        let count: Int
        let bytes: Int64

        var id: CollectedKind { kind }

        init(_ store: any CollectedKindStore) {
            kind = store.kind
            (count, bytes) = store.summary()
        }
    }

    let collected: [Collected]

    var body: some View {
        ForEach(collected) { collected in
            LabeledContent(
                Self.title(collected.kind),
                value: "\(collected.count) · \(collected.bytes.formatted(.byteCount(style: .file, spellsOutZero: false)))"
            )
            .accessibilityIdentifier("Collected.\(collected.kind.rawValue)")
        }
    }

    private static func title(_ kind: CollectedKind) -> String {
        switch kind {
        case .notes: "Notes"
        case .logEntries: "Estimation log entries"
        case .bundles: "Capture bundles"
        case .weighedRecords: "Weighed records"
        case .spokenRequests: "Spoken requests"
        }
    }
}

/// Whether a capture bundle is written for each attempt (training 9.2). Shown while developer mode is on.
struct CaptureBundlesSwitch: View {
    @AppStorage(AttemptRecorder.captureBundlesKey) private var isOn = true

    var body: some View {
        Toggle("Capture bundles", isOn: $isOn)
            .accessibilityIdentifier("CaptureBundlesSwitch")
    }
}
