import Glucose
import SwiftUI

/// The sensor pairing sheet (glucose 6.1): each sensor the search finds, by the name it
/// announces, as it is found. A tap pairs with that one. The search runs while the sheet shows
/// and ends when it closes.
struct SensorPairingPage: View {
    static let sheetName = "SensorPairing"

    let sensor: SensorSource

    @Environment(\.dismiss) private var dismiss
    @State private var found: [FoundSensor] = []

    var body: some View {
        List(found) { item in
            Button(item.name) { confirm(item) }
        }
        .accessibilityIdentifier("SensorPairingPage")
        .noteScreen("Settings/Glucose/SensorPairing")
        .overlay {
            if found.isEmpty {
                ProgressView()
            }
        }
        .navigationTitle("Sensor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("PairingClose")
            }
        }
        // The task ends with the sheet, which drops the stream and so ends the search.
        .task {
            for await item in await sensor.startPairing() where !found.contains(item) {
                found.append(item)
            }
        }
    }

    private func confirm(_ item: FoundSensor) {
        Task {
            await sensor.confirm(item)
            dismiss()
        }
    }
}
