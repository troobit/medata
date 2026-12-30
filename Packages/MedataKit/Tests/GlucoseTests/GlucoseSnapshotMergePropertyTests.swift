import Foundation
import Records
import Testing
import WidgetShared
@testable import Glucose

/// Property: for any snapshot and fetched set, `merged` equals what the ingestor stores from the
/// same inputs as a non-exempt `libreLinkUp` delivery, so a widget and Home agree (glucose 8.3, 11.5).
struct GlucoseSnapshotMergePropertyTests {
    private struct Shown: Equatable {
        let time: Date
        let mmol: Double
        let provenance: String
    }

    @Test(arguments: [31, 32, 33, 34, 35, 36] as [UInt64])
    func mergedEqualsWhatTheIngestorStores(seed: UInt64) throws {
        var generator = Seeded(seed)
        for _ in 0..<15 {
            let database = try GlucoseDatabase()
            // What the app holds: readings from all three sources, sometimes with a
            // deletion among them, and sometimes none from a background source at all.
            for _ in 0..<Int.random(in: 0...4, using: &generator) {
                let source = [SourceID.appleHealth, .libreLinkUp, .sensor].randomElement(using: &generator)!
                try database.ingest(source, (0..<Int.random(in: 0...8, using: &generator)).map { _ in
                    let time = base + Double(Int.random(in: 0...3600, using: &generator))
                    let mmol = Double(Int.random(in: 30...200, using: &generator)) / 10
                    return source == .appleHealth && Bool.random(using: &generator) ? bgl(mmol, at: time, sample: UUID()) : cgm(mmol, at: time)
                })
            }
            if Bool.random(using: &generator), let gone = try database.readings().randomElement(using: &generator) {
                try database.delete([gone.seq])
            }
            let stored = try database.readings()
            let through = try database.state().cgmDeletedThrough
            let snapshot = GlucoseSnapshot(
                points: stored.compactMap { reading in
                    Provenance(rawValue: reading.kind).map { GlucosePoint(time: reading.time, mmol: reading.value, provenance: $0, seq: reading.seq) }
                },
                holdWindowMinutes: 15, target: TargetRange(lower: 3.9, upper: 10.0), libreLinkUpSelected: true,
                cgmDeletedThrough: through.map { Date(timeIntervalSince1970: Double($0) / 1000) }
            )
            let fetched = (0..<Int.random(in: 0...12, using: &generator)).map { _ in
                GlucosePoint(
                    time: base + Double(Int.random(in: 0...5400, using: &generator)),
                    mmol: Double(Int.random(in: 30...200, using: &generator)) / 10, provenance: .cgm, seq: nil
                )
            }

            let merged = snapshot.merged(with: fetched)
            try database.ingest(.libreLinkUp, fetched.map { IncomingReading(point: $0) })

            let shown = merged.map { Shown(time: $0.time, mmol: $0.mmol, provenance: $0.provenance.rawValue) }
            let held = try database.readings().sorted { ($0.time, $0.seq) < ($1.time, $1.seq) }
                .map { Shown(time: $0.time, mmol: $0.value, provenance: $0.kind) }
            #expect(shown == held)
        }
    }
}
