/// One setting a module keeps outside the database, as it hands it to the export archive
/// (records 12.1). It is here so every module can supply its own.
public struct ExportSetting: Equatable, Sendable {
    public let owner: String
    public let key: String
    public let value: String

    public init(owner: String, key: String, value: String) {
        self.owner = owner
        self.key = key
        self.value = value
    }
}
