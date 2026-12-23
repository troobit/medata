import Estimation
import Foundation
import Platform
import RemoteEstimation

/// What remote estimation reads and sends through (estimation design, Remote estimation; Settings):
/// the bundled model list, where the keys are kept, and the client for a provider given its key.
struct RemoteServices: Sendable {
    /// Where the switch, the selected entry, the timeout and the last refusal are kept (13.2, 13.3,
    /// 13.7, 13.10).
    static let onKey = "remoteEstimation.on"
    static let modelKey = "remoteEstimation.model"
    static let timeoutKey = "remoteEstimation.timeout"
    static let lastRefusalKey = "remoteEstimation.lastRefusal"

    let list: RemoteModelList
    let credentials: any CredentialStore
    /// The client that carries a request to the provider, made with its key.
    let client: @Sendable (RemoteProvider, String) -> any RemoteEstimating

    /// The bundled `remote-models.json` with the Keychain and the provider clients; nil where the
    /// list does not load, and remote estimation is then never due. A Debug build given
    /// `MEDATA_REMOTE` answers with a scripted double and keeps keys in memory.
    static func load(bundle: Bundle = .main, log: Log) -> RemoteServices? {
        guard let url = bundle.url(forResource: "remote-models", withExtension: "json"),
              let list = try? RemoteModelList.load(Data(contentsOf: url))
        else {
            log.error("remote.unavailable", .code("model_list"))
            return nil
        }
        #if DEBUG
        if let scripted = ScriptedRemote.fromEnvironment() {
            return RemoteServices(list: list, credentials: scripted.credentials, client: { _, _ in scripted })
        }
        #endif
        return RemoteServices(list: list, credentials: Credentials()) { provider, key in
            ProviderClient(provider: provider, key: key, log: log)
        }
    }

    /// The selected entry: the one kept, or the default where none is or it has left the list (13.3).
    func selected(_ defaults: UserDefaults) -> RemoteModel {
        list.model(id: defaults.string(forKey: Self.modelKey))
    }

    /// Whether a key is stored for the provider (13.6); an unreadable store counts as none.
    func hasKey(_ provider: RemoteProvider) -> Bool {
        guard let key = try? credentials.get(provider.credentialKey) else { return false }
        return !key.isEmpty
    }

    /// Remote estimation as it stands, read at the shutter tap (12.1, 13.10).
    func settings(_ defaults: UserDefaults) -> RemoteSettings {
        let model = selected(defaults)
        return RemoteSettings(
            on: defaults.bool(forKey: Self.onKey), model: model, timeout: .seconds(Self.timeout(defaults)), hasKey: hasKey(model.provider)
        )
    }

    /// What the Settings row and About show (13.8).
    func status(on: Bool, modelID: String?) -> RemoteEstimationStatus {
        guard on else { return .off }
        let model = list.model(id: modelID)
        return .on(provider: model.provider.name, model: model.displayName, modelTag: model.tag)
    }

    /// The timeout in seconds: the one kept, in range and on a step, or 15 (13.10).
    static func timeout(_ defaults: UserDefaults) -> Int {
        // A value given as a launch argument is a string; `integer(forKey:)` reads both.
        guard defaults.object(forKey: timeoutKey) != nil else { return RemoteSettings.defaultTimeout }
        let stored = defaults.integer(forKey: timeoutKey)
        let step = RemoteSettings.timeoutStep
        let range = RemoteSettings.timeouts
        return min(max((stored / step) * step, range.lowerBound), range.upperBound)
    }

    /// Keeps a refused request's reason until a later one is answered (13.7).
    static func note(_ record: RemoteRecord, in defaults: UserDefaults) {
        switch record.outcome {
        case .refused: defaults.set(record.reason ?? "The provider refused the request.", forKey: lastRefusalKey)
        case .answered: defaults.removeObject(forKey: lastRefusalKey)
        default: break
        }
    }
}
