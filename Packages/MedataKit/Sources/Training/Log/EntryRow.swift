import Foundation

/// One line of a log entry's detail: a member's name and its value (training 12.6).
public struct EntryRow: Sendable, Equatable, Identifiable {
    /// The member's name after those of the values it is in, as the stored entry has them.
    public let path: [String]
    public let label: String
    /// Nothing for a member that only holds others; `none` for one that is absent or an empty list.
    public let value: String?

    public init(path: [String], label: String, value: String?) {
        self.path = path
        self.label = label
        self.value = value
    }

    public var id: [String] { path }
    /// How many values the member is in.
    public var depth: Int { path.count - 1 }
}

extension EstimationLogEntry {
    /// A row for every member at every depth, in the order they are declared. They are read from
    /// the entry's own structure, so a member added to it has its row with no change here.
    public func rows(zone: TimeZone = .current) -> [EntryRow] {
        Self.members(of: self).flatMap { Self.rows($0, in: [], zone: zone) }
    }

    private typealias Member = (name: String, label: String, value: Any)

    private static func rows(_ member: Member, in path: [String], zone: TimeZone) -> [EntryRow] {
        let path = path + [member.name]
        guard let value = held(member.value) else { return [EntryRow(path: path, label: member.label, value: "none")] }
        if let text = text(value, zone: zone) { return [EntryRow(path: path, label: member.label, value: text)] }
        let members = members(of: value)
        guard members.isEmpty else {
            return [EntryRow(path: path, label: member.label, value: nil)] + members.flatMap { rows($0, in: path, zone: zone) }
        }
        let isList = [.collection, .dictionary].contains(Mirror(reflecting: value).displayStyle)
        return [EntryRow(path: path, label: member.label, value: isList ? "none" : "\(value)")]
    }

    /// What an optional holds, or the value itself.
    private static func held(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        return mirror.displayStyle == .optional ? mirror.children.first?.value : value
    }

    private static func members(of value: Any) -> [Member] {
        if let values = value as? [String: Any] {
            return values.sorted { $0.key < $1.key }.map { ($0.key, $0.key, $0.value) }
        }
        return Mirror(reflecting: value).children.enumerated().map { index, child in
            guard let name = child.label else { return ("\(index)", "\(index + 1)", child.value) }
            return (name, words(name), child.value)
        }
    }

    /// A single value as text; nothing for one that holds others.
    private static func text(_ value: Any, zone: TimeZone) -> String? {
        let locale = Locale(identifier: "en_IE")
        switch value {
        case let text as String: return text
        case let id as UUID: return id.uuidString
        case let flag as Bool: return flag ? "yes" : "no"
        case let number as Int: return "\(number)"
        case let number as Double: return number.formatted(.number.precision(.significantDigits(1...6)).grouping(.never).locale(locale))
        case let date as Date:
            let style = Date.FormatStyle(locale: locale, timeZone: zone)
            let time = date.formatted(style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
            return "\(date.formatted(style.day().month(.abbreviated).year())), \(time)"
        case let name as any RawRepresentable: return "\(name.rawValue)"
        default: return nil
        }
    }

    /// `ownScaleReliability` as `Own scale reliability`.
    private static func words(_ name: String) -> String {
        let spaced = name.reduce(into: "") { $0 += $1.isUppercase ? " \($1.lowercased())" : "\($1)" }
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}
