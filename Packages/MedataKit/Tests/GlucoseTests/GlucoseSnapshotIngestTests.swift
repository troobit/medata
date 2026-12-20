import Foundation
import GRDB
import Records
import Testing
@testable import Glucose
import WidgetShared

/// What a widget shows from its own fetch is what the app stores when it drains the widget's
/// file (glucose 8.3, 11.5): `GlucoseSnapshot.merged` against `GlucoseIngestor`.
struct GlucoseSnapshotIngestTests {
    @Test(arguments: 0..<100)
    func mergedEqualsWhatTheIngestorStoresFromTheSameInputs(seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        let db = try GlucoseDatabase()

        // A database holding the snapshot's points, at most one cgm a minute as stored readings are.
        var minutes = Set<Int64>()
        let points = (0..<Int.random(in: 0...20, using: &random)).compactMap { _ -> GlucosePoint? in
            let provenance: Provenance = Bool.random(using: &random) ? .cgm : .bgl
            let point = GlucosePoint(time: Self.time(using: &random), mmol: Self.value(using: &random), provenance: provenance, seq: nil)
            guard provenance == .bgl || minutes.insert(GlucoseRules.minute(of: point.time)).inserted else { return nil }
            return point
        }.sorted { $0.time < $1.time }
        let through = Bool.random(using: &random) ? Self.time(using: &random) : nil
        let drafts = points.map { ReadingDraft(time: $0.time, value: $0.mmol, kind: $0.provenance.rawValue, mark: SourceID.sensor.rawValue) }
        try db.write { connection in
            try db.log.insert(drafts, in: connection)
            try connection.execute(sql: "UPDATE glucose_state SET cgm_delivered_through = ? WHERE id = 1", arguments: [through?.milliseconds])
        }
        let snapshot = GlucoseSnapshot(
            points: points, holdWindowMinutes: 15, target: TargetRange(lower: 3.9, upper: 10.0), libreLinkUpSelected: true,
            cgmDeliveredThrough: through
        )
        let fetched = (0..<Int.random(in: 0...20, using: &random)).map { _ in
            GlucosePoint(time: Self.time(using: &random), mmol: Self.value(using: &random), provenance: .cgm, seq: nil)
        }

        try db.ingest(.libreLinkUp, fetched)

        let stored = try db.readings().map { Self.key(GlucosePoint(time: $0.time, mmol: $0.value, provenance: Provenance(rawValue: $0.kind)!, seq: nil)) }
        #expect(stored.sorted() == snapshot.merged(with: fetched).map(Self.key).sorted(), "seed \(seed)")
    }

    /// A point without its `seq`, comparable and sortable.
    static func key(_ point: GlucosePoint) -> String {
        "\(point.time.milliseconds) \(point.provenance.rawValue) \(point.mmol)"
    }

    /// A time in a two-hour span, to the second.
    static func time(using random: inout SplitMix64) -> Date {
        at(0, seconds: Double(Int.random(in: 0..<7200, using: &random)))
    }

    static func value(using random: inout SplitMix64) -> Double {
        Double(Int.random(in: 22...250, using: &random)) / 10
    }
}
