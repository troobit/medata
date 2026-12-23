import SwiftUI

/// Benchmark. Empty until the training spec fills it; the name is shown so the UI tests can find the page.
struct BenchmarkPage: View {
    var body: some View {
        Text("Benchmark")
            .accessibilityIdentifier("BenchmarkPage")
            .noteScreen("Settings/Benchmark")
            .navigationTitle("Benchmark")
    }
}
