import Foundation

/// The licence record a bundled model or food database carries, in the shape the training tools write
/// (training 2.5). About shows its attributions (platform 8.4).
public struct LicenceRecord: Codable, Equatable, Sendable {
    public enum SourceKind: String, Codable, Sendable { case dataset, weights }

    public struct Source: Codable, Equatable, Sendable {
        public var name: String
        public var kind: SourceKind
        public var version: String
        public var licence: String
        public var attribution: String

        public init(name: String, kind: SourceKind, version: String, licence: String, attribution: String) {
            self.name = name
            self.kind = kind
            self.version = version
            self.licence = licence
            self.attribution = attribution
        }
    }

    public var sources: [Source]
    /// Every licence name at the strictest rank among the sources.
    public var strictest: [String]
    /// `licence not recorded` where the model or food database had no record (training 2.7).
    public var note: String?

    public init(sources: [Source], strictest: [String], note: String? = nil) {
        self.sources = sources
        self.strictest = strictest
        self.note = note
    }
}
