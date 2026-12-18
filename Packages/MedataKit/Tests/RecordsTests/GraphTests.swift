import Foundation
import GRDB
import Platform
import Testing
@testable import Records

/// `EventLog.graphData` against a database in a temporary directory, and `GraphSeries.build` on
/// values, in `Europe/Dublin` (records 11.1–11.7, 11.9, 11.12, 11.14).
final class GraphTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "GraphTests-\(UUID())")
    private let storage: Storage
    private let log: EventLog
    private let calendar: Calendar
    /// Thursday 15 January 2026 in Dublin.
    private let day: Period

    init() throws {
        storage = try Storage(directory: directory, schema: [RecordsSchema.create])
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        log = EventLog(storage: storage, zone: { dublin })
        calendar = .medata(zone: dublin)
        day = Period(.day, containing: try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12))), calendar: calendar)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    @discardableResult
    private func write<T>(_ updates: (Database) throws -> T) throws -> T {
        try storage.database.write(updates)
    }

    private func read<T>(_ value: (Database) throws -> T) throws -> T {
        try storage.database.read(value)
    }

    /// `minutes` after the start of the day period; negative for before it.
    private func at(_ minutes: Double) -> Date {
        day.interval.start + minutes * 60
    }

    @discardableResult
    private func event(_ type: EventType, at time: Date, value: Double?, kind: String? = nil) throws -> Event {
        try write { try log.insert(EventDraft(type: type, time: time, value: value, kind: kind, mark: "manual"), in: $0) }
    }

    private func readings(_ kind: String, _ points: [(Date, Double)]) throws {
        let drafts = points.map { ReadingDraft(time: $0.0, value: $0.1, kind: kind, mark: kind == "bgl" ? "manual" : "libre") }
        try write { try log.insert(drafts, in: $0) }
    }

    private func data(_ period: Period? = nil, withDayList: Bool = false) throws -> GraphData {
        try read { try log.graphData(for: period ?? day, withDayList: withDayList, in: $0) }
    }

    private func build(_ data: GraphData, axis: GlucoseAxis = .automatic, target: ClosedRange<Double>? = 3.9 ... 10.0) -> GraphSeries.Output {
        GraphSeries.build(data, period: day, axis: axis, target: target)
    }

    private func points(_ minutes: [Double], value: Double = 6.0) -> [GraphPoint] {
        minutes.map { GraphPoint(time: at($0), value: value) }
    }

    // MARK: Fetch (11.1, 11.6, 11.12)

    @Test func graphDataHoldsEveryReadingAndRecordOfThePeriodAtItsOwnTimeAndValue() throws {
        try readings("cgm", [(at(-1), 4.0), (at(0), 5.0), (at(1), 5.5), (at(1), 5.6), (at(1439), 7.0), (day.interval.end, 9.0)])
        try readings("bgl", [(at(600), 6.2)])
        let meal = try event(.meal, at: at(480), value: 47)
        let unestimated = try event(.meal, at: at(720), value: nil)
        let intake = try event(.intake, at: at(500), value: 30)
        try event(.intake, at: at(-10), value: 99)
        try event(.insulin, at: at(470), value: 6, kind: "bolus")
        try event(.insulin, at: at(1320), value: 14, kind: "basal")
        try event(.activity, at: at(900), value: 45, kind: "walk")

        let data = try data()
        #expect(data.cgm == [GraphPoint(time: at(0), value: 5.0), .init(time: at(1), value: 5.5), .init(time: at(1), value: 5.6), .init(time: at(1439), value: 7.0)])
        #expect(data.bgl == [GraphPoint(time: at(600), value: 6.2)])
        #expect(data.carbs == [
            GraphData.Carbs(id: meal.id, time: at(480), grams: 47), .init(id: intake.id, time: at(500), grams: 30),
            .init(id: unestimated.id, time: at(720), grams: nil),
        ])
        #expect(data.insulin == [GraphData.Dose(time: at(470), units: 6, kind: "bolus"), .init(time: at(1320), units: 14, kind: "basal")])
        #expect(data.activities == [GraphData.Activity(time: at(900), minutes: 45)])
        #expect(data.dayList.isEmpty, "no day list unless asked for")
    }

    /// One reading a minute for the whole day, with no aggregation or sampling (11.1).
    @Test func everyReadingIsReturned() throws {
        let stored = (0 ..< 1440).map { (at(Double($0)), 4 + Double($0 % 97) / 10) }
        try readings("cgm", stored)
        let data = try data()
        #expect(data.cgm.count == 1440)
        #expect(data.cgm == stored.map { GraphPoint(time: $0.0, value: $0.1) })
    }

    /// An activity's time is when it ended, and none lasts more than 999 minutes, so one that ends
    /// after the period and began inside it has a time before the end plus 999 minutes (11.6).
    @Test func anActivityThatEndsAfterThePeriodIsFound() throws {
        let end = (day.interval.end.timeIntervalSince(day.interval.start)) / 60
        try event(.activity, at: at(-0.001), value: 30)               // ended before the period
        try event(.activity, at: at(end + 30), value: 60)              // began inside, ends after
        try event(.activity, at: at(end + 998), value: 999)            // began inside, ends after
        try event(.activity, at: at(end + 999), value: 999)            // began at the end
        let found = try data().activities.map(\.time)
        #expect(found == [at(end + 30), at(end + 998)])
    }

    @Test func theDayListHoldsTheMealsIntakesAndDosesNewestFirst() throws {
        let meal = try event(.meal, at: at(480), value: nil)
        let dose = try event(.insulin, at: at(470), value: 6, kind: "bolus")
        let intake = try event(.intake, at: at(500), value: 30)
        let sameInstant = try event(.intake, at: at(500), value: 12)
        try event(.activity, at: at(510), value: 30)
        try event(.intake, at: at(1440), value: 30)                    // the next day
        try readings("bgl", [(at(490), 6.0)])

        #expect(try data(withDayList: true).dayList == [sameInstant, intake, meal, dose])
    }

    @Test func bothGlucoseReadsAreAnsweredFromReadingKindTimeAlone() throws {
        for kind in ["cgm", "bgl"] {
            let plan = try read {
                try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN \(EventLog.graphReadingsSQL)", arguments: [kind, 0, 1])
            }.map { $0["detail"] as String }
            #expect(plan.contains { $0.contains("COVERING INDEX reading_kind_time") }, "\(plan)")
            #expect(!plan.contains { $0.contains("TEMP B-TREE") }, "\(plan)")
        }
    }

    // MARK: cgm line (11.2)

    @Test func aGapOfExactly15MinutesJoinsAnd15Minutes1MillisecondBreaks() {
        let joined = build(GraphData(cgm: points([0, 15, 30])))
        #expect(joined.cgm.map(\.count) == [3])

        let gap = GraphSeries.gap
        let split = build(GraphData(cgm: [
            GraphPoint(time: at(0), value: 5), GraphPoint(time: at(0) + gap, value: 5), GraphPoint(time: at(0) + 2 * gap + 0.001, value: 5),
            GraphPoint(time: at(0) + 3 * gap + 0.001, value: 5),
        ]))
        #expect(split.cgm.map(\.count) == [2, 2])
    }

    @Test func aReadingWithAGapOnBothSidesIsAPoint() {
        let series = build(GraphData(cgm: points([0, 1, 2, 40, 80, 81])))
        #expect(series.cgm.map(\.count) == [3, 1, 2])
        #expect(series.cgm[1] == [GraphPoint(time: at(40), value: 6.0)])
        #expect(build(GraphData(cgm: points([300]))).cgm == [[GraphPoint(time: at(300), value: 6.0)]])
    }

    /// Seeded random gaps: every reading is in exactly one segment, in order, with no gap over 15
    /// minutes inside a segment and one over 15 minutes between segments (11.1, 11.2).
    @Test(arguments: [1, 2, 3]) func theLineHoldsOneElementPerReading(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        var minute = 0.0
        let input = (0 ..< 5_000).map { _ in
            minute += [1, 1, 1, 5, 15, 16, 30].randomElement(using: &random)!
            return GraphPoint(time: at(0) + minute * 60, value: Double.random(in: 2 ... 25, using: &random))
        }
        let segments = build(GraphData(cgm: input)).cgm
        #expect(segments.flatMap(\.self) == input)
        for segment in segments {
            #expect(zip(segment, segment.dropFirst()).allSatisfy { $1.time.timeIntervalSince($0.time) <= GraphSeries.gap })
        }
        #expect(zip(segments, segments.dropFirst()).allSatisfy { $1[0].time.timeIntervalSince($0.last!.time) > GraphSeries.gap })
    }

    // MARK: bgl (11.3)

    @Test func bglReadingsAreMarkersJoinedByADashedLineOnlyWithTwoOrMore() {
        let one = build(GraphData(cgm: points([0, 1]), bgl: points([0.5], value: 7.0)))
        #expect(one.bgl == points([0.5], value: 7.0))
        #expect(!one.bglLine)
        #expect(one.cgm.flatMap(\.self) == points([0, 1]), "a bgl reading never joins the cgm line")

        let two = build(GraphData(bgl: points([60, 600], value: 7.0)))
        #expect(two.bglLine)
        #expect(two.cgm.isEmpty)
    }

    // MARK: Carbohydrate (11.4)

    @Test func aMealWithNoTotalGivesNoBar() {
        let id = (UUID(), UUID(), UUID())
        let series = build(GraphData(carbs: [
            GraphData.Carbs(id: id.0, time: at(480), grams: 47), .init(id: id.1, time: at(720), grams: nil), .init(id: id.2, time: at(800), grams: 0),
        ]))
        #expect(series.bars == [GraphSeries.Bar(id: id.0, time: at(480), grams: 47), .init(id: id.2, time: at(800), grams: 0)])
    }

    @Test(arguments: [([62.0, 30], 70.0), ([60], 60), ([40], 50), ([], 50), ([0], 50), ([999], 1000), ([50.5], 60)] as [([Double], Double)])
    func theGramsAxisIsTheTallestBarRoundedUpToTensAnd50AtLeast(grams: [Double], maximum: Double) {
        let carbs = grams.enumerated().map { GraphData.Carbs(id: UUID(), time: at(Double($0.offset)), grams: $0.element) }
        #expect(build(GraphData(carbs: carbs)).gramsMaximum == maximum)
    }

    // MARK: Insulin (11.5)

    @Test func everyDoseIsPlottedWithItsKind() {
        let doses = [GraphData.Dose(time: at(470), units: 6, kind: "bolus"), .init(time: at(1320), units: 14, kind: "basal")]
        #expect(build(GraphData(insulin: doses)).insulin == doses)
    }

    // MARK: Activity (11.6)

    @Test func activityIsClippedAtBothEdgesAndDroppedWhenNothingOfItIsInside() {
        let end = day.interval.end.timeIntervalSince(day.interval.start) / 60
        let series = build(GraphData(activities: [
            GraphData.Activity(time: at(30), minutes: 90),               // began before the period
            GraphData.Activity(time: at(600), minutes: 45),              // inside
            GraphData.Activity(time: at(end + 30), minutes: 60),         // ends after the period
            GraphData.Activity(time: at(end + 60), minutes: end + 120),  // covers the whole period
            GraphData.Activity(time: at(0), minutes: 60),                // ended at the start
            GraphData.Activity(time: at(end + 90), minutes: 90),         // began at the end
            GraphData.Activity(time: at(700), minutes: nil),             // no duration: a marker
            GraphData.Activity(time: at(end + 10), minutes: nil),        // a marker after the period
        ]))
        #expect(series.activitySpans == [
            DateInterval(start: day.interval.start, end: at(30)),
            DateInterval(start: at(555), end: at(600)),
            DateInterval(start: at(end - 30), end: day.interval.end),
            day.interval,
        ])
        #expect(series.activityMarkers == [at(700)])
    }

    // MARK: Target and glucose axis (11.7–11.9)

    @Test func theTargetRangeIsPassedThrough() {
        #expect(build(GraphData(), target: 4.0 ... 9.0).target == 4.0 ... 9.0)
        #expect(build(GraphData(), target: nil).target == nil)
    }

    @Test func aFixedMaximumClampsEveryPlottedGlucoseValueToIt() {
        let data = GraphData(
            cgm: [GraphPoint(time: at(0), value: 9.9), .init(time: at(1), value: 10.0), .init(time: at(2), value: 22.4)],
            bgl: [GraphPoint(time: at(3), value: 15.0), .init(time: at(4), value: 4.1)]
        )
        let series = build(data, axis: .fixed(10))
        #expect(series.glucoseMaximum == 10)
        #expect(series.cgm.flatMap(\.self).map(\.value) == [9.9, 10.0, 10.0])
        #expect(series.bgl.map(\.value) == [10.0, 4.1])
        #expect(series.bgl.map(\.time) == [at(3), at(4)], "a clamped reading keeps its time")
    }

    /// Automatic: the greater of the highest reading and the target's upper bound, rounded up to an
    /// even whole number; with neither, the default target's upper bound of 10.
    @Test(arguments: [
        ([13.1], 10.0, 14.0), ([8.2], 10.0, 10.0), ([12.0], 10.0, 12.0), ([12.01], 10.0, 14.0), ([7.1], nil, 8.0),
        ([], 10.5, 12.0), ([], nil, 10.0), ([4.0, 21.9], 10.0, 22.0),
    ] as [([Double], Double?, Double)])
    func theAutomaticAxisRule(highest: [Double], targetUpper: Double?, maximum: Double) {
        let data = GraphData(cgm: highest.enumerated().map { GraphPoint(time: at(Double($0.offset)), value: $0.element) })
        let series = build(data, target: targetUpper.map { 3.9 ... $0 })
        #expect(series.glucoseMaximum == maximum)
        #expect(series.cgm.flatMap(\.self).map(\.value) == highest, "automatic clamps nothing")
    }

    @Test func theBglReadingsCountTowardsTheAutomaticAxis() {
        let series = build(GraphData(cgm: points([0], value: 6.0), bgl: points([1], value: 16.5)))
        #expect(series.glucoseMaximum == 18)
    }

    @Test func withNoReadingThereIsNoGlucose() {
        #expect(!build(GraphData(carbs: [.init(id: UUID(), time: at(1), grams: 30)])).hasGlucose)
        #expect(build(GraphData(bgl: points([1]))).hasGlucose)
        #expect(build(GraphData(cgm: points([1]))).hasGlucose)
    }
}
