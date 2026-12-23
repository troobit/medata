import Foundation
import Platform

/// A provider of remote vision models (13.4).
public enum RemoteProvider: String, Sendable, Codable, CaseIterable {
    case anthropic, openai

    /// As Settings and About name it.
    public var name: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        }
    }

    /// Where its key is kept.
    public var credentialKey: CredentialKey {
        switch self {
        case .anthropic: .remoteAnthropic
        case .openai: .remoteOpenAI
        }
    }
}

/// One entry of the bundled model list (13.4): its provider, the one exact model identifier a
/// request names (13.5), a display name and a tag.
public struct RemoteModel: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var provider: RemoteProvider
    public var modelIdentifier: String
    public var displayName: String
    /// Lowercase, as `sonnet5.5` (12.11).
    public var tag: String
    public var isDefault: Bool

    public init(id: String, provider: RemoteProvider, modelIdentifier: String, displayName: String, tag: String, isDefault: Bool) {
        self.id = id
        self.provider = provider
        self.modelIdentifier = modelIdentifier
        self.displayName = displayName
        self.tag = tag
        self.isDefault = isDefault
    }
}

public enum RemoteModelListError: Error, Equatable {
    /// The list must have exactly one default entry.
    case defaults(Int)
}

/// The bundled `remote-models.json` (13.3, 13.4). It is decoded once at launch and has no writer in
/// the app.
public struct RemoteModelList: Sendable, Codable, Equatable {
    public var models: [RemoteModel]

    public init(models: [RemoteModel]) {
        self.models = models
    }

    /// Throws where the file does not decode or does not have exactly one default entry.
    public static func load(_ data: Data) throws -> RemoteModelList {
        let list = try JSONDecoder().decode(RemoteModelList.self, from: data)
        let defaults = list.models.filter(\.isDefault).count
        guard defaults == 1 else { throw RemoteModelListError.defaults(defaults) }
        return list
    }

    /// The default selection.
    public var defaultModel: RemoteModel {
        models.first(where: \.isDefault)!
    }

    /// The entry the user selected by its `id`, or the default where there is none or it is no
    /// longer in the list.
    public func model(id: String?) -> RemoteModel {
        models.first { $0.id == id } ?? defaultModel
    }

    /// The providers the list holds, each once, in the order of their first entry.
    public var providers: [RemoteProvider] {
        var providers: [RemoteProvider] = []
        for model in models where !providers.contains(model.provider) {
            providers.append(model.provider)
        }
        return providers
    }
}
