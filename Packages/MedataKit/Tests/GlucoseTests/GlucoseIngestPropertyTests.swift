import Foundation
import GRDB
import Records
import Testing
@testable import Glucose
import WidgetShared

/// Seeded random deliveries from the three sources, interleaved with deletions and exemptions,
/// with the ingest properties checked after every step (glucose design, Testing Strategy). A
/// failure names the seed and step to replay.
struct GlucoseIngestPropertyTests {
    static let steps = 40

    @Test(arguments: 0..<60)
    func theIngestPropertiesHoldAfterEveryStep(seed: Int) throws {
        var random = SplitMix64(seed: UInt64(seed))
        let db = try GlucoseDatabase()
        let samples = Self.samples(using: &random)
        var firstSeen: [Int64: Reading] = [:]

        for step in 0..<Self.steps {
            let context = Comment(rawValue: "seed \(seed), step \(step)")
            switch Int.random(in: 0..<10, using: &random) {
            case 0, 1:
                let stored = try db.readings()
                guard let victim = stored.randomElement(using: &random) else { continue }
                try db.write { try db.log.delete(.rows(events: [], readings: [victim.seq]), in: $0) }
            case 2:
                try db.ingestor.exemptNextDelivery()
            default:
                let delivery = Self.delivery(samples: samples, using: &random)
                let exempt = try db.isExempt()
                let through = try db.deliveredThrough()
                let before = Set(try db.readings().map(\.seq))

                try db.ingestor.ingest(delivery)
                let once = try db.everything()

                // After a deletion or not, a source held to the delivered-through time stores
                // nothing at or before it.
                if delivery.source != .appleHealth, !exempt, let through {
                    let added = try db.readings().filter { !before.contains($0.seq) }
                    #expect(added.allSatisfy { $0.time > through }, context)
                }

                try db.ingestor.ingest(delivery)
                #expect(try db.everything() == once, "ingesting twice differs from once; \(context)")
            }

            let stored = try db.readings()
            let cgmMinutes = stored.filter { $0.kind == "cgm" }.map { GlucoseRules.minute(of: $0.time) }
            #expect(Set(cgmMinutes).count == cgmMinutes.count, "two cgm readings in one minute; \(context)")
            for reading in stored {
                if let first = firstSeen[reading.seq] {
                    #expect(reading == first, "a stored reading changed; \(context)")
                } else {
                    firstSeen[reading.seq] = reading
                }
            }
        }
    }

    /// Apple Health `bgl` samples, each with one identity, time and value, so a sample delivered
    /// again is the same sample.
    static func samples(using random: inout SplitMix64) -> [IncomingReading] {
        (0..<12).map { _ in
            IncomingReading(point: bgl(time(using: &random), value(using: &random)), healthSampleID: UUID())
        }
    }

    static func delivery(samples: [IncomingReading], using random: inout SplitMix64) -> Delivery {
        let source = [SourceID.appleHealth, .libreLinkUp, .sensor].randomElement(using: &random)!
        let readings = (0..<Int.random(in: 0...8, using: &random)).map { _ in
            if source == .appleHealth, Bool.random(using: &random) {
                return samples.randomElement(using: &random)!
            }
            return IncomingReading(point: cgm(time(using: &random), value(using: &random)))
        }
        guard source == .appleHealth else { return Delivery(source: source, readings: readings) }
        let writers = [HealthWriter(bundleID: "com.example.\(Int.random(in: 0..<3, using: &random))", name: "Writer", provenance: .cgm)]
        return Delivery(source: source, readings: readings, healthAnchor: Data([UInt8.random(in: 0...255, using: &random)]), healthWriters: writers)
    }

    /// A time in a two-hour span, to the second, so readings meet in a minute often.
    static func time(using random: inout SplitMix64) -> Date {
        at(0, seconds: Double(Int.random(in: 0..<7200, using: &random)))
    }

    static func value(using random: inout SplitMix64) -> Double {
        Double(Int.random(in: 22...250, using: &random)) / 10
    }
}
