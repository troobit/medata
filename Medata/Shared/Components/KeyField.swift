import SwiftUI

/// A field for one of the user's keys. It is committed by return, by leaving the field and by
/// leaving the page.
struct KeyField: View {
    private let title: String
    private let commit: (String) -> Void
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(title: String, stored: String, commit: @escaping (String) -> Void) {
        self.title = title
        self.commit = commit
        _text = State(initialValue: stored)
    }

    var body: some View {
        SecureField(title, text: $text)
            .focused($isFocused)
            .onSubmit { commit(text) }
            .onChange(of: isFocused) { if !isFocused { commit(text) } }
            .onDisappear { commit(text) }
    }
}
