/// The licence record a bundled model or food database carries (training 2.5–2.7), which About
/// shows (platform 8.4). Its JSON is the record training's tools write: `sources` and `strictest`,
/// and, for a model or database that had no record, `note` (`licence not recorded`) with both lists
/// empty.
public struct LicenceRecord: Sendable, Equatable, Codable {
    /// A dataset or set of starting weights the model or database derives from.
    public struct Source: Sendable, Equatable, Codable {
        public var name: String
        /// `dataset` or `weights`.
        public var kind: String
        public var version: String
        public var licence: String
        /// The attribution text, shown in full.
        public var attribution: String

        public init(name: String, kind: String, version: String, licence: String, attribution: String) {
            self.name = name
            self.kind = kind
            self.version = version
            self.licence = licence
            self.attribution = attribution
        }
    }

    public var sources: [Source]
    /// Every licence name at the strictest rank present.
    public var strictest: [String]
    public var note: String?

    public init(sources: [Source], strictest: [String], note: String? = nil) {
        self.sources = sources
        self.strictest = strictest
        self.note = note
    }
}
