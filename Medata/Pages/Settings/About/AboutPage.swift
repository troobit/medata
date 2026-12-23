import Platform
import SwiftUI

/// About (platform 8.2–8.4; copy from `specs/platform/visual/pages/about.md`): the attributions from
/// the licence records the build's models and food database carry, the estimation method, the legal
/// lines and the build stamp. No attribution is written here; each is shown in full, as recorded.
struct AboutPage: View {
    let modelLicences: [LicenceRecord]
    let foodDatabaseLicences: [LicenceRecord]
    let remoteEstimation: RemoteEstimationStatus

    var body: some View {
        let attributions = Self.attributions(models: modelLicences, foodDatabase: foodDatabaseLicences)
        List {
            if !attributions.isEmpty {
                Section("Data sources") {
                    ForEach(attributions, id: \.self) { Text($0) }
                }
            }
            Section("Method") {
                Text(Self.method(remoteEstimation))
            }
            Section {
                ForEach(Self.legalLines(remoteEstimation), id: \.self) { Text($0) }
            }
            Section {
                LabeledContent("Build", value: BuildInfo.stamp)
            }
        }
        .accessibilityIdentifier("AboutPage")
        .noteScreen("Settings/About")
        .navigationTitle("About")
    }

    /// One line per source, in the order supplied and each once; a record with no licence recorded
    /// gives `Model — licence not recorded` or `Food database — licence not recorded`. A source whose
    /// record holds no attribution text is shown by its name and licence.
    static func attributions(models: [LicenceRecord], foodDatabase: [LicenceRecord]) -> [String] {
        var lines: [String] = []
        for (carrier, records) in [("Model", models), ("Food database", foodDatabase)] {
            for record in records {
                if let note = record.note {
                    lines.append("\(carrier) — \(note)")
                }
                for source in record.sources {
                    lines.append(source.attribution.isEmpty ? "\(source.name) — \(source.licence)" : source.attribution)
                }
            }
        }
        var seen: Set<String> = []
        return lines.filter { seen.insert($0).inserted }
    }

    /// `Not a medical device`, then where processing happens (8.3).
    static func legalLines(_ remote: RemoteEstimationStatus) -> [String] {
        switch remote {
        case .off:
            ["Not a medical device", "All processing is on-device where possible."]
        case .on(let provider, let modelTag, _):
            ["Not a medical device", "Meal photos are sent to \(provider) (\(modelTag)) when estimating."]
        }
    }

    /// The estimation method in one paragraph, naming the remote model while remote estimation is on.
    static func method(_ remote: RemoteEstimationStatus) -> String {
        let onDevice = "The phone outlines the foods and measures each one's volume in several ways: from the depth "
            + "sensor, from the photo with the depth sensor, from the photo alone with its scale set by the depth "
            + "sensor, from a card beside the plate, from the second photo, or by the model itself. A ranking measured "
            + "on weighed meals picks which volume is used, and the phone multiplies it by density and composition "
            + "values from the bundled food database."
        guard case .on(let provider, let modelTag, _) = remote else { return onDevice }
        return onDevice + " With remote estimation on, \(provider) (\(modelTag)) names each food, or names and "
            + "weighs it, from the photo and the phone's measurements, and the figures it gives carry the tag "
            + "\(modelTag)."
    }
}
