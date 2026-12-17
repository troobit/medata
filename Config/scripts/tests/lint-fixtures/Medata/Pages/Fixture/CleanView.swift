// Passes every rule: tokens, glass, placements and colour words in comments and strings.
// A comment may mention URLSession, Color.red or identifierForVendor.
import Foundation
import SwiftUI

struct CleanView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text("Red, URLSession and CLLocation")
            .font(.headline)
            .foregroundStyle(Color.textSecondary)
            .glassEffect(.clear)
            .preferredColorScheme(.dark)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("Save") {} } }
    }

    func read(_ file: URL) throws -> Data {
        try Data(contentsOf: file)
    }
}
