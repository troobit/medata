import Foundation
import GRDB
import Records
import Testing
import WidgetShared
@testable import Glucose

/// Properties of ingestion, over seeded random deliveries from the three sources interleaved with
/// deletions (glucose design, Testing Strategy).
struct GlucoseIngestPropertyTests {
    /// What must never differ from when a reading was stored (1.4, 2.2).
    private struct Kept: Equatable {
        let time: Date
        let value: Double
        let kind: String
        let mark: String

        init(_ reading: Reading) {
            time = reading.time
            value = reading.value
            kind = reading.kind
            mark = reading.mark
        }
    }

    /// Everything the ingestor writes, to compare two databases.
    private struct Contents: Equatable {
        let readings: [Kept]
        let disputed: [Date]
        let samples: Set<String>
        let state: GlucoseState
    }

    private func contents(_ database: GlucoseDatabase) throws -> Contents {
        let readings = try database.readings()
        let disputed = try database.disputed()
        return Contents(
            readings: readings.map(Kept.init),
            disputed: readings.filter { disputed.contains($0.seq) }.map(\.time),
            samples: try database.read { try String.fetchSet($0, sql: "SELECT health_sample_id FROM glucose_reading WHERE health_sample_id IS NOT NULL") },
            state: try database.state()
        )
    }

    /// A delivery of up to 12 readings within two hours of `base`, at whole seconds, so several
    /// fall in one minute. Apple Health sends both provenances, each with its sample.
    private func delivery(using generator: inout Seeded) -> Delivery {
        let source = [SourceID.appleHealth, .libreLinkUp, .sensor].randomElement(using: &generator)!
        let readings = (0..<Int.random(in: 0...12, using: &generator)).map { _ in
            let time = base + Double(Int.random(in: 0...7200, using: &generator))
            let mmol = Double(Int.random(in: 30...200, using: &generator)) / 10
            let isBgl = source == .appleHealth && Int.random(in: 0..<4, using: &generator) == 0
            return IncomingReading(
                point: GlucosePoint(time: time, mmol: mmol, provenance: isBgl ? .bgl : .cgm, seq: nil),
                healthSampleID: source == .appleHealth ? UUID() : nil
            )
        }
        return Delivery(source: source, readings: readings, healthAnchor: source == .appleHealth ? Data([UInt8.random(in: 0...255, using: &generator)]) : nil)
    }

    @Test(arguments: [11, 12, 13, 14] as [UInt64])
    func theStoredReadingsKeepTheirInvariants(seed: UInt64) throws {
        var generator = Seeded(seed)
        let database = try GlucoseDatabase()
        var kept: [Int64: Kept] = [:]

        for _ in 0..<120 {
            let action = Int.random(in: 0..<10, using: &generator)
            if action == 0 {
                try database.exemptNextDelivery()
            } else if action <= 2, let gone = try database.readings().randomElement(using: &generator) {
                // After a deletion, a non-exempt delivery from LibreLinkUp or the sensor restores
                // nothing at or before the delivered-through time (7.1).
                try database.delete([gone.seq])
                kept[gone.seq] = nil
                let state = try database.state()
                if !state.exemptNextDelivery, let through = state.cgmDeliveredThrough {
                    let source = Bool.random(using: &generator) ? SourceID.libreLinkUp : .sensor
                    let old = (0..<8).map { _ in
                        cgm(6.0, at: Date(timeIntervalSince1970: Double(through) / 1000) - Double(Int.random(in: 0...7200, using: &generator)))
                    }
                    let before = try database.readings()
                    #expect(try database.ingest(source, old + [cgm(6.0, at: gone.time)].filter { GlucoseRules.milliseconds(of: $0.point.time) <= through }) == IngestResult(stored: 0, refused: 0, disputed: 0))
                    #expect(try database.readings() == before)
                }
            } else {
                try database.ingestor.ingest(delivery(using: &generator))
            }

            let readings = try database.readings()
            // At most one `cgm` reading a minute (2.1).
            let cgmMinutes = readings.filter { $0.kind == "cgm" }.map { GlucoseRules.minute(of: $0.time) }
            #expect(Set(cgmMinutes).count == cgmMinutes.count)
            // No stored reading has changed, and none has gone but by deletion (1.4, 2.2).
            for reading in readings {
                if let first = kept[reading.seq] {
                    #expect(Kept(reading) == first)
                } else {
                    kept[reading.seq] = Kept(reading)
                }
            }
            #expect(Set(readings.map(\.seq)) == Set(kept.keys))
            // A mark belongs to a stored reading (7.4).
            #expect(try database.disputed().isSubset(of: Set(readings.map(\.seq))))
        }
    }

    @Test(arguments: [21, 22, 23, 24] as [UInt64])
    func ingestingADeliveryTwiceEqualsIngestingItOnce(seed: UInt64) throws {
        var generator = Seeded(seed)
        let (once, twice) = (try GlucoseDatabase(), try GlucoseDatabase())
        for _ in 0..<60 {
            if Int.random(in: 0..<8, using: &generator) == 0 {
                try once.exemptNextDelivery()
                try twice.exemptNextDelivery()
            }
            let delivery = delivery(using: &generator)
            try once.ingestor.ingest(delivery)
            try twice.ingestor.ingest(delivery)
            let again = try twice.ingestor.ingest(delivery)
            #expect(again.stored == 0)
            #expect(again.disputed == 0)
            #expect(try contents(once) == contents(twice))
        }
    }
}
