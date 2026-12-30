import Foundation
import GRDB
import Platform

/// What developer mode collects (training 9.1; voice 7.2).
public enum CollectedKind: String, Sendable, CaseIterable {
    case notes, logEntries, bundles, weighedRecords, spokenRequests
}

/// The store of one kind: what the Developer page counts, and what the platform's size, delete-all
/// and delete-for-meal calls reach (9.3 to 9.5).
public protocol CollectedKindStore: DeveloperCollector {
    var kind: CollectedKind { get }
    /// How many there are and the bytes they take; none where they cannot be read.
    func summary() -> (count: Int, bytes: Int64)
}

extension CollectedKindStore {
    public func collectedBytes() -> Int64 {
        summary().bytes
    }
}

extension Storage {
    /// A table's rows, and the sum over them of the bytes `size` gives.
    func summary(of table: String, size: String) -> (count: Int, bytes: Int64) {
        let row = try? database.read { try Row.fetchOne($0, sql: "SELECT count(*), coalesce(sum(\(size)), 0) FROM \(table)") }
        return row.map { ($0[0], $0[1]) } ?? (0, 0)
    }

    func deleteAll(from table: String) throws {
        try database.write { try $0.execute(sql: "DELETE FROM \(table)") }
    }
}
