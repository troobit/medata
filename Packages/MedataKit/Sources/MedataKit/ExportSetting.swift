import Foundation
import Records

/// A setting a module keeps outside the database, written to the export archive's
/// `exported_setting` table (records 12.1; records design, Export, step 3). `MedataKit` makes the
/// rows from each module's store, since no module can depend on `MedataKit`.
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

extension Presets {
    /// One row for `records.presets`: the presets as they stand, as a JSON array (12.1).
    public var exportSettings: [ExportSetting] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // An array of presets always encodes.
        let value = String(decoding: (try? encoder.encode(all())) ?? Data("[]".utf8), as: UTF8.self)
        return [ExportSetting(owner: "records", key: Presets.key, value: value)]
    }
}
