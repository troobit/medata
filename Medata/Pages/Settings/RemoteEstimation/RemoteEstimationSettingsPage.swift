import Estimation
import SwiftUI
import Tokens

/// Settings › Remote estimation (estimation 13.2 to 13.10): one switch and, while it is on, the
/// model, the user's own key for each provider, and how long an answer is waited for. A capture
/// reads all of it at the shutter tap.
struct RemoteEstimationSettingsPage: View {
    private let store: RemoteEstimationStore
    @AppStorage(RemoteDefaults.isOn) private var isOn = false
    @AppStorage(RemoteDefaults.model) private var modelID: String?
    @AppStorage(RemoteDefaults.timeout) private var timeout = RemoteDefaults.standardTimeout
    @AppStorage(RemoteDefaults.lastRefusal) private var lastRefusal: String?
    @State private var keyed: Set<RemoteProvider>

    init(store: RemoteEstimationStore = AppModels.remote) {
        self.store = store
        _keyed = State(initialValue: Self.keyed(in: store))
    }

    private static func keyed(in store: RemoteEstimationStore) -> Set<RemoteProvider> {
        Set(RemoteProvider.allCases.filter { store.key(for: $0) != nil })
    }

    var body: some View {
        Form {
            Toggle("Remote estimation", isOn: $isOn)
                .accessibilityIdentifier("RemoteEstimationSwitch")
            if isOn {
                model
                keys
                Section {
                    Stepper(value: $timeout, in: RemoteDefaults.timeouts, step: RemoteDefaults.timeoutStep) {
                        LabeledContent("Timeout", value: "\(timeout) s")
                    }
                    .accessibilityIdentifier("RemoteTimeout")
                }
            }
        }
        .accessibilityIdentifier("RemoteEstimationSettingsPage")
        .noteScreen("Settings/RemoteEstimation")
        .navigationTitle("Remote estimation")
    }

    @ViewBuilder private var model: some View {
        let selected = store.models.selected(modelID)
        Section {
            Picker("Model", selection: Binding(get: { selected?.id }, set: { modelID = $0 })) {
                ForEach(store.models.models) { Text($0.displayName).tag(Optional($0.id)) }
            }
            .accessibilityIdentifier("RemoteModel")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let selected, !keyed.contains(selected.provider) {
                    Text("A key is needed")
                        .accessibilityIdentifier("RemoteKeyNeeded")
                }
                if let lastRefusal {
                    Text(lastRefusal)
                        .accessibilityIdentifier("RemoteLastRefusal")
                }
            }
        }
    }

    private var keys: some View {
        Section("Keys") {
            ForEach(RemoteProvider.allCases, id: \.self) { provider in
                KeyField(provider: provider, stored: store.key(for: provider) ?? "") { text in
                    store.setKey(text, for: provider)
                    keyed = Self.keyed(in: store)
                }
            }
        }
    }
}

/// One provider's key. It is committed by return, by leaving the field and by leaving the page.
private struct KeyField: View {
    let provider: RemoteProvider
    let commit: (String) -> Void
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(provider: RemoteProvider, stored: String, commit: @escaping (String) -> Void) {
        self.provider = provider
        self.commit = commit
        _text = State(initialValue: stored)
    }

    var body: some View {
        SecureField(provider.displayName, text: $text)
            .focused($isFocused)
            .onSubmit { commit(text) }
            .onChange(of: isFocused) { if !isFocused { commit(text) } }
            .onDisappear { commit(text) }
            .accessibilityIdentifier("RemoteKey.\(provider.rawValue)")
    }
}
