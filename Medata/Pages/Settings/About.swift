import Platform
import SwiftUI
import Tokens

/// Where the numbers come from and what the app is not (platform 8.2 to 8.4).
/// The copy is that of `specs/platform/visual/pages/about.md`.
struct AboutPage: View {
    static let notMedicalDevice = "Not a medical device"
    static let stamp = BuildInfo.stamp

    /// The records the build's models and food database carry. No attribution is written in this file.
    let records: [LicenceRecord]
    let status: RemoteEstimationStatus

    /// One line per source, as recorded and never shortened; a source several records name shows once.
    var attributions: [String] {
        var lines: [String] = []
        for record in records {
            let recorded = record.sources.map { $0.attribution.isEmpty ? "\($0.name) — \($0.licence)" : $0.attribution }
            for line in recorded + [record.note].compactMap(\.self) where !lines.contains(line) {
                lines.append(line)
            }
        }
        return lines
    }

    var method: String {
        let onDevice = """
            The phone outlines the foods and measures each one's volume in several ways: from the depth sensor, \
            from the photo with the depth sensor, from the photo alone with its scale set by the depth sensor, \
            a card beside the plate, the second photo or the model itself. A ranking measured on weighed meals \
            picks which volume is used, and the phone multiplies it by density and composition values from the \
            bundled food database.
            """
        guard status.isOn else { return onDevice }
        return onDevice + " With remote estimation on, \(status.provider) (\(status.model)) names each food, "
            + "or names and weighs it, from the photo and the phone's measurements, and its figures carry its tag."
    }

    var processingLine: String {
        status.isOn
            ? "Meal photos are sent to \(status.provider) (\(status.model)) when estimating."
            : "All processing is on-device where possible."
    }

    var body: some View {
        List {
            if !attributions.isEmpty {
                Section("Data sources") {
                    ForEach(attributions, id: \.self) { Text($0) }
                }
            }
            Section("Method") {
                Text(method)
            }
            Section {
                Text(Self.notMedicalDevice)
                Text(processingLine)
            } footer: {
                Text(Self.stamp)
                    .font(.metadata)
                    .monospaced()
                    .accessibilityIdentifier("about.stamp")
            }
        }
        .accessibilityIdentifier("page.settings.about")
        .navigationTitle("About")
    }
}
