// Fails colour_outside_tokens once on each line marked `expect`.
import SwiftUI
import UIKit

struct ColourView: View {
    var body: some View {
        VStack {
            Text("a").foregroundStyle(Color(red: 1, green: 0, blue: 0)) // expect
            Text("b").foregroundStyle(#colorLiteral(red: 1, green: 0, blue: 0, alpha: 1)) // expect
            Text("c").foregroundStyle(Color.red) // expect
            Text("d").foregroundStyle(.secondary) // expect
            Text("e").background(Color(uiColor: .systemGroupedBackground)) // expect
            Text("f").tint(.systemGreen) // expect
            Text("g").background(UIColor.label.cgColor == nil ? .black : .white) // expect
        }
    }
}
