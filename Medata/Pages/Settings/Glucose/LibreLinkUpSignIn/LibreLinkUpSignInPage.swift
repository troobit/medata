import Glucose
import SwiftUI
import Tokens

/// The LibreLinkUp sign-in sheet (glucose 5.1, 5.2): the account's email and password and one
/// action. It closes when the account is confirmed and says why otherwise. The fields are handed
/// to the source and live no longer than the sheet.
struct LibreLinkUpSignInPage: View {
    static let sheetName = "LibreLinkUpSignIn"

    let source: LibreLinkUpSource

    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var failure: SourceFailure?
    @State private var isConnecting = false

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("SignInEmail")
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("SignInPassword")
            } footer: {
                if let failure {
                    Text(failure.line)
                        .accessibilityIdentifier("SignInFailure")
                }
            }
            Section {
                Button("Connect", action: connect)
                    .disabled(email.isEmpty || password.isEmpty || isConnecting)
                    .accessibilityIdentifier("SignInConnect")
            }
        }
        .accessibilityIdentifier("LibreLinkUpSignInPage")
        .noteScreen("Settings/Glucose/LibreLinkUpSignIn")
        .navigationTitle("LibreLinkUp")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton()
                    .accessibilityIdentifier("SignInClose")
            }
        }
    }

    private func connect() {
        isConnecting = true
        Task {
            failure = await source.connect(email: email, password: password)
            isConnecting = false
            if failure == nil {
                dismiss()
            }
        }
    }
}
