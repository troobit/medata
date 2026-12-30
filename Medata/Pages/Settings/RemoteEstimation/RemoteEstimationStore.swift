import Estimation
import Foundation
import Platform

/// The remote settings kept in `UserDefaults` (estimation design, Settings).
nonisolated enum RemoteDefaults {
    static let isOn = "remoteEstimation.on"
    /// The selected entry's `id`.
    static let model = "remoteEstimation.model"
    /// Whole seconds.
    static let timeout = "remoteEstimation.timeout"
    /// The provider's reason for the last refusal, until a later request is answered (13.7).
    static let lastRefusal = "remoteEstimation.lastRefusal"

    static let standardTimeout = 15
    static let timeouts = 5...60
    static let timeoutStep = 5
}

/// The remote settings and the user's keys, as the Remote estimation page writes them and a
/// capture reads them.
nonisolated struct RemoteEstimationStore: Sendable {
    var models: RemoteModelList
    /// `UserDefaults` is documented as thread-safe but is not declared `Sendable`.
    nonisolated(unsafe) var defaults = UserDefaults.standard
    var credentials: any CredentialStore = Credentials()

    /// Everything a capture needs to send its request, read at the shutter tap (13.2).
    struct AtTap {
        var settings: RemoteSettings
        var key: String
    }

    var selected: RemoteModel? {
        models.selected(defaults.string(forKey: RemoteDefaults.model))
    }

    /// Nothing while the switch is off or no key is stored for the selected model's provider: no request is then sent.
    func atTap() -> AtTap? {
        guard defaults.bool(forKey: RemoteDefaults.isOn), let model = selected, let key = key(for: model.provider) else { return nil }
        let timeout = defaults.object(forKey: RemoteDefaults.timeout) as? Int ?? RemoteDefaults.standardTimeout
        return AtTap(settings: RemoteSettings(isOn: true, model: model, hasKey: true, timeout: .seconds(timeout)), key: key)
    }

    /// Keeps the reason a request was refused, until one is answered.
    func finished(_ record: RemoteRecord) {
        switch record.outcome {
        case .refused: defaults.set(record.reason, forKey: RemoteDefaults.lastRefusal)
        case .answered: defaults.removeObject(forKey: RemoteDefaults.lastRefusal)
        case .timeout, .invalid, .rateLimited, .networkError: break
        }
    }

    // MARK: the keys

    func key(for provider: RemoteProvider) -> String? {
        (try? credentials.get(provider.credential)).flatMap { $0 }
    }

    /// Keeps the text as the provider's key; no text removes it.
    func setKey(_ text: String, for provider: RemoteProvider) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != self.key(for: provider) ?? "" else { return }
        do {
            if key.isEmpty {
                try credentials.delete(provider.credential)
            } else {
                try credentials.set(key, for: provider.credential)
            }
        } catch {
            Log(category: "settings").error("remote_key.unsaved", .code(provider.rawValue))
        }
    }

    // MARK: what Settings and About show

    /// What the Settings row and About say (13.8).
    var status: RemoteEstimationStatus {
        guard defaults.bool(forKey: RemoteDefaults.isOn), let model = selected else { return .off }
        return .on(provider: model.provider.displayName, modelTag: model.tag, modelName: model.displayName)
    }
}
