import Platform
import SwiftUI

/// A key the user types for a service. It is committed by return, by leaving the field and by leaving the page.
struct KeyField: View {
    let title: String
    let commit: (String) -> Void
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(_ title: String, stored: String, commit: @escaping (String) -> Void) {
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

nonisolated extension CredentialStore {
    /// The key kept, or nil where there is none or the store cannot be read.
    func typedKey(_ key: CredentialKey) -> String? {
        (try? get(key)).flatMap { $0 }
    }

    /// Keeps the text as the key; no text removes it. `name` is what a failure is logged by.
    func setTypedKey(_ text: String, for key: CredentialKey, name: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != typedKey(key) ?? "" else { return }
        do {
            if typed.isEmpty {
                try delete(key)
            } else {
                try set(typed, for: key)
            }
        } catch {
            Log(category: "settings").error("key.unsaved", .code(name))
        }
    }
}
