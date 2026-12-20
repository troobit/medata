import Glucose
import SwiftUI

/// Pairing the sensor (glucose 6.1): each sensor the search finds, by the name it announces, as
/// it is found; tapping one pairs it. The search runs while the sheet shows, so closing it ends
/// the search, and pairing happens only with the app in the foreground.
struct SensorPairingPage: View {
    static let sheetName = "SensorPairing"

    let source: SensorSource

    @Environment(\.dismiss) private var dismiss
    @State private var found: [FoundSensor] = []

    var body: some View {
        List(found) { sensor in
            Button(sensor.name) { confirm(sensor) }
        }
        .overlay {
            if found.isEmpty {
                ProgressView()
            }
        }
        .accessibilityIdentifier("SensorPairingPage")
        .navigationTitle("Sensor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("SensorPairingClose")
            }
        }
        // Cancelled when the sheet closes, which ends the search.
        .task {
            for await sensor in await source.startPairing() {
                found.append(sensor)
            }
        }
    }

    private func confirm(_ sensor: FoundSensor) {
        Task {
            await source.confirm(sensor)
            dismiss()
        }
    }
}
