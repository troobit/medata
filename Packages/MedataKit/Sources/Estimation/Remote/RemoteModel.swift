import Foundation
import Platform

/// A company whose models a photo can be sent to (13.4).
public enum RemoteProvider: String, Sendable, Codable, CaseIterable {
    case anthropic, openai

    public var displayName: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        }
    }

    /// Where the user's key for the provider is kept (13.3).
    public var credential: CredentialKey {
        switch self {
        case .anthropic: .remoteAnthropic
        case .openai: .remoteOpenAI
        }
    }
}

/// One entry of the bundled list (13.4).
public struct RemoteModel: Sendable, Codable, Equatable, Identifiable {
    /// What the setting keeps.
    public var id: String
    public var provider: RemoteProvider
    /// The exact identifier a request names; no other model is ever sent to (13.5).
    public var modelIdentifier: String
    public var displayName: String
    /// Lowercase, as it follows a food's name (12.11).
    public var tag: String
    public var isDefault: Bool

    public init(id: String, provider: RemoteProvider, modelIdentifier: String, displayName: String, tag: String, isDefault: Bool = false) {
        self.id = id
        self.provider = provider
        self.modelIdentifier = modelIdentifier
        self.displayName = displayName
        self.tag = tag
        self.isDefault = isDefault
    }

    enum CodingKeys: String, CodingKey {
        case id, provider, modelIdentifier, displayName, tag, isDefault
    }

    /// The file marks only the default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        provider = try container.decode(RemoteProvider.self, forKey: .provider)
        modelIdentifier = try container.decode(String.self, forKey: .modelIdentifier)
        displayName = try container.decode(String.self, forKey: .displayName)
        tag = try container.decode(String.self, forKey: .tag)
        isDefault = try container.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
    }
}

/// The models a build offers: `remote-models.json`.
public struct RemoteModelList: Sendable, Equatable {
    public var models: [RemoteModel]

    public init(models: [RemoteModel]) {
        self.models = models
    }

    /// The build's file.
    public init(_ file: Data) throws {
        models = try JSONDecoder().decode([RemoteModel].self, from: file)
    }

    /// The entry the setting names; the default where it names none, or one this build does not carry.
    public func selected(_ id: String?) -> RemoteModel? {
        models.first { $0.id == id } ?? models.first(where: \.isDefault)
    }
}
