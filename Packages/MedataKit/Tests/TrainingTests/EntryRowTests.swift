import Foundation
import Testing
@testable import Estimation
@testable import Training

/// The rows of the Estimation log's detail (training 12.6).
struct EntryRowTests {
    private let zone = TimeZone(identifier: "Europe/Dublin")!

    /// Every member set, the ones an estimate and a refusal never have together included.
    private var full: EstimationLogEntry {
        let record = TestAttempt.record()
        var entry = EstimationLogEntry(attempt: record, remote: RemoteSummary(record), bundle: .written)
        entry.refusal = .noScale
        entry.error = "segmenter.failed"
        entry.tierBound = 0.18
        entry.remote?.cost = 0.0123
        return entry
    }

    private func rows(_ entry: EstimationLogEntry) -> [[String]: EntryRow] {
        Dictionary(uniqueKeysWithValues: entry.rows(zone: zone).map { ($0.path, $0) })
    }

    /// Each value of the stored JSON, by the names it is under, read with no help from the entry's type.
    private func stored(_ value: Any, _ path: [String] = []) -> [[String]] {
        let inner: [(String, Any)]
        switch value {
        case let object as [String: Any]: inner = object.map { ($0, $1) }
        case let list as [Any]: inner = list.enumerated().map { ("\($0)", $1) }
        default: inner = []
        }
        return (path.isEmpty ? [] : [path]) + inner.flatMap { stored($1, path + [$0]) }
    }

    @Test func everyMemberOfTheStoredEntryHasItsLabelledRow() throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(full))
        let stored = stored(object)
        let rows = rows(full)
        #expect(stored.count > 100)
        for path in stored {
            let row = try #require(rows[path], "\(path.joined(separator: "."))")
            #expect(!row.label.isEmpty)
        }
        // A value is a value, and only what holds others has none.
        for (path, row) in rows where row.value == nil {
            #expect(rows.keys.contains { $0.count > path.count && $0.starts(with: path) }, "\(path)")
        }
    }

    @Test func aRowHasItsNameInWordsAndItsValueAsText() {
        let rows = rows(full)
        func row(_ path: String...) -> [String?] { [rows[path]?.label, rows[path]?.value] }
        #expect(row("time") == ["Time", "15 Jan 2027, 08:00:00"])
        #expect(row("recorded") == ["Recorded", "no"])
        #expect(row("result") == ["Result", "estimate"])
        #expect(row("refusal") == ["Refusal", "noScale"])
        #expect(row("carbohydrate") == ["Carbohydrate", "48"])
        #expect(row("ownScaleReliability") == ["Own scale reliability", "0.42"])
        #expect(row("choosableMethods", "2") == ["3", "depth+fused"])
        #expect(row("surface", "residual") == ["Residual", "1.75"])
        #expect(row("leastMemoryBytes") == ["Least memory bytes", "912000000"])
        #expect(row("foods") == ["Foods", nil])
        #expect(row("foods", "0", "methods", "depth", "calibrated") == ["Calibrated", "150"])
        #expect(row("models", "0", "identity", "source") == ["Source", "bundled"])
        #expect(row("remote", "latencyMs") == ["Latency ms", "4200"])
        #expect(row("remote", "cost") == ["Cost", "0.0123"])
        #expect(rows[["foods", "0", "methods", "depth", "calibrated"]]?.depth == 4)
    }

    @Test func aMemberThatHoldsNothingSaysSo() {
        var record = TestAttempt.record { _ in .failed(kind: nil, partial: nil) }
        record.modelOutputs = nil
        record.leastMemory = nil
        let rows = rows(EstimationLogEntry(attempt: record, remote: nil, bundle: .off))
        for name in ["error", "leastMemoryBytes", "carbohydrate", "surface", "remote", "foods", "models"] {
            #expect(rows[[name]]?.value == "none", "\(name)")
        }
    }

    @Test func theRowsAreInTheOrderTheEntryDeclaresThemEachUnderWhatHoldsIt() {
        let rows = full.rows(zone: zone)
        #expect(rows.filter { $0.depth == 0 }.map(\.path[0]) == Mirror(reflecting: full).children.compactMap(\.label))
        for (row, next) in zip(rows, rows.dropFirst()) where next.depth > row.depth {
            #expect(next.path.dropLast() == row.path[...])
        }
        #expect(Set(rows.map(\.id)).count == rows.count)
    }
}
