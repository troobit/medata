import Estimation
import Platform
import SwiftUI
import Tokens

/// Settings › Remote estimation (estimation 13.2–13.8, 13.10): one switch, off by default; while it
/// is on, the model from the bundled list, a key field for each provider in it, the timeout, `A key
/// is needed` while the selected provider has none, and the reason of the last refused request
/// until a later one is answered. Each value applies from the next capture.
struct RemoteEstimationSettingsPage: View {
    /// Nil where the bundled list did not load; the switch then shows alone.
    let remote: RemoteServices?

    @AppStorage(RemoteServices.onKey) private var on = false
    @AppStorage(RemoteServices.modelKey) private var modelID: String?
    @AppStorage(RemoteServices.timeoutKey) private var timeout = RemoteSettings.defaultTimeout
    @AppStorage(RemoteServices.lastRefusalKey) private var lastRefusal: String?
    /// What each key field holds before it is committed.
    @State private var typed: [RemoteProvider: String] = [:]
    /// The providers a key is stored for.
    @State private var stored: Set<RemoteProvider> = []

    var body: some View {
        List {
            Toggle("Remote estimation", isOn: $on)
                .accessibilityIdentifier("RemoteEstimationSwitch")
            if on, let remote {
                Section {
                    Picker("Model", selection: selection(remote)) {
                        ForEach(remote.list.models) { Text($0.displayName).tag($0.id) }
                    }
                    .accessibilityIdentifier("RemoteModel")
                    if !stored.contains(remote.list.model(id: modelID).provider) {
                        Text("A key is needed")
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("RemoteKeyNeeded")
                    }
                }
                Section("Keys") {
                    ForEach(remote.list.providers, id: \.self) { provider in
                        SecureField(provider.name, text: field(provider), prompt: Text(stored.contains(provider) ? "Key stored" : "Key"))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .onSubmit { commit(provider, remote) }
                            .accessibilityIdentifier("RemoteKey.\(provider.rawValue)")
                    }
                }
                Section {
                    Stepper(value: $timeout, in: RemoteSettings.timeouts, step: RemoteSettings.timeoutStep) {
                        LabeledContent("Timeout", value: "\(timeout) s")
                    }
                    .accessibilityIdentifier("RemoteTimeout")
                }
                if let lastRefusal {
                    Section("Last request refused") {
                        Text(lastRefusal)
                            .accessibilityIdentifier("RemoteLastRefusal")
                    }
                }
            }
        }
        .accessibilityIdentifier("RemoteEstimationSettingsPage")
        .navigationTitle("Remote estimation")
        .onAppear {
            if let remote { stored = Set(remote.list.providers.filter(remote.hasKey)) }
        }
    }

    /// The selected entry's `id`; the default while none is kept.
    private func selection(_ remote: RemoteServices) -> Binding<String> {
        Binding { remote.list.model(id: modelID).id } set: { modelID = $0 }
    }

    private func field(_ provider: RemoteProvider) -> Binding<String> {
        Binding { typed[provider] ?? "" } set: { typed[provider] = $0 }
    }

    /// Stores the key, or removes it where the field is empty, as the field is committed (13.3).
    private func commit(_ provider: RemoteProvider, _ remote: RemoteServices) {
        let key = (typed[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            try? remote.credentials.delete(provider.credentialKey)
        } else {
            try? remote.credentials.set(key, for: provider.credentialKey)
        }
        typed[provider] = nil
        stored = Set(remote.list.providers.filter(remote.hasKey))
    }
}

/// The Settings row, showing the selected model's display name while the switch is on (13.8).
struct RemoteEstimationRow: View {
    let title: String
    let remote: RemoteServices?

    @AppStorage(RemoteServices.onKey) private var on = false
    @AppStorage(RemoteServices.modelKey) private var modelID: String?

    var body: some View {
        if on, let remote, case .on(_, let model, _) = remote.status(on: on, modelID: modelID) {
            LabeledContent(title, value: model)
        } else {
            Text(title)
        }
    }
}
