import Navigation
import SwiftUI

/// The entry sheet. Empty until the records spec fills it; the mode's name is shown so the UI
/// tests can read which mode is open.
struct EntryPage: View {
    let mode: EntryMode

    var body: some View {
        Text(String(describing: mode))
            .accessibilityIdentifier("EntryPage")
    }
}
