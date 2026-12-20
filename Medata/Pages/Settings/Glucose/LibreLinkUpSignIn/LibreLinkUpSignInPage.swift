import Glucose
import SwiftUI

/// Connecting LibreLinkUp (glucose 5.1, 5.2): the account's email and password and one action.
/// The fields are handed to `connect` and kept by nothing else; the sheet closes when the account
/// is connected and otherwise says why it was not.
struct LibreLinkUpSignInPage: View {
    static let sheetName = "LibreLinkUpSignIn"

    let source: LibreLinkUpSource

    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var failure: SourceFailure?
    @State private var signingIn = false

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("LibreLinkUpEmail")
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("LibreLinkUpPassword")
            } footer: {
                if let failure {
                    Text(failure.line)
                        .accessibilityIdentifier("LibreLinkUpFailure")
                }
            }
            Section {
                Button("Sign In", action: signIn)
                    .disabled(email.isEmpty || password.isEmpty || signingIn)
                    .accessibilityIdentifier("LibreLinkUpSignIn")
            }
        }
        .accessibilityIdentifier("LibreLinkUpSignInPage")
        .navigationTitle("LibreLinkUp")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("LibreLinkUpSignInClose")
            }
        }
    }

    private func signIn() {
        signingIn = true
        failure = nil
        Task {
            do throws(SourceFailure) {
                try await source.connect(email: email, password: password)
                dismiss()
            } catch {
                failure = error
            }
            signingIn = false
        }
    }
}
