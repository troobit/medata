import Foundation
import Training

/// What a command found: its tables, then how many inputs it skipped for each reason (1.4), then
/// what a reader of its figures has to know. The text and the JSON hold the same.
struct Report {
    /// What every report of accuracy ends with (1.6).
    static let weighedByChoice = "Meals were weighed when the developer chose to, not on days fixed in advance."

    var tables: [Table]
    /// Nothing for a command that skips no input.
    var skipped: [(reason: String, count: Int)]
    var statement: String?

    init(tables: [Table]) {
        self.tables = tables
        skipped = []
    }

    init<Reason>(tables: [Table], skipped: SkipTally<Reason>, statement: String? = nil) {
        self.tables = tables
        self.skipped = skipped.counts.map { ($0.reason.rawValue, $0.count) }
        self.statement = statement
    }

    var text: String {
        var blocks = tables.map { "\($0.title)\n" + Self.aligned([$0.columns] + $0.rows.map { $0.map(\.text) }) }
        if !skipped.isEmpty { blocks.append("skipped\n" + Self.aligned(skipped.map { [$0.reason, "\($0.count)"] })) }
        if let statement { blocks.append(statement) }
        return blocks.joined(separator: "\n\n")
    }

    /// One member for each table by its title, a list of rows keyed by column; `skipped`, the counts by reason; and `statement`.
    func json() throws -> Data {
        var members: [String: Member] = [:]
        for table in tables {
            members[table.title] = .rows(table.rows.map { Dictionary(uniqueKeysWithValues: zip(table.columns, $0)) })
        }
        if !skipped.isEmpty { members["skipped"] = .counts(Dictionary(uniqueKeysWithValues: skipped.map { ($0.reason, $0.count) })) }
        if let statement { members["statement"] = .text(statement) }
        return try JSONEncoder.file.encode(members) + Data("\n".utf8)
    }

    private enum Member: Encodable {
        case rows([[String: Cell]])
        case counts([String: Int])
        case text(String)

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .rows(let rows): try container.encode(rows)
            case .counts(let counts): try container.encode(counts)
            case .text(let text): try container.encode(text)
            }
        }
    }

    /// Lines with each column as wide as its longest cell.
    private static func aligned(_ rows: [[String]]) -> String {
        var widths: [Int] = []
        for row in rows {
            for (column, cell) in row.enumerated() {
                if column == widths.count { widths.append(0) }
                widths[column] = max(widths[column], cell.count)
            }
        }
        return rows.map { row in
            row.enumerated().map { column, cell in
                column == row.count - 1 ? cell : cell.padding(toLength: widths[column] + 2, withPad: " ", startingAt: 0)
            }.joined()
        }.joined(separator: "\n")
    }
}

struct Table {
    var title: String
    var columns: [String]
    var rows: [[Cell]]
}

/// One value of a table. The JSON holds a number whole; the text shows six significant digits.
enum Cell: Encodable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    case text(String)
    case integer(Int)
    case number(Double)
    /// A value of several members, in one cell.
    case json(any Encodable & Sendable)
    /// There is none to give.
    case absent

    init(stringLiteral value: String) { self = .text(value) }
    init(integerLiteral value: Int) { self = .integer(value) }
    init(floatLiteral value: Double) { self = .number(value) }

    /// A number, or none.
    static func optional(_ value: Double?) -> Cell { value.map(Cell.number) ?? .absent }
    static func optional(_ value: String?) -> Cell { value.map(Cell.text) ?? .absent }

    var text: String {
        switch self {
        case .text(let value): value
        case .integer(let value): "\(value)"
        case .number(let value): String(format: "%.6g", value)
        case .json(let value): (try? MedataTools.json(value)) ?? "-"
        case .absent: "-"
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .json(let value): try container.encode(value)
        case .absent: try container.encodeNil()
        }
    }
}

/// A value on one line. Sorted keys, so the same value always gives the same text.
func json(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

extension JSONEncoder {
    /// The form of every file the tool writes: the same content gives the same bytes.
    static var file: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
