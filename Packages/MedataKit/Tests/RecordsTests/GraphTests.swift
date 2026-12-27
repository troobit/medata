import Foundation
import GRDB
@testable import Records
import Testing

/// What the Graph reads for a period and the series built from it (records 11.1–11.7, 11.9,
/// 11.14). The period is the UTC day holding `base`, 2027-01-15, and `base` is 08:00 on it.
struct GraphTests {
    private let records: RecordsDatabase
    private var log: EventLog { records.log }
    private let period: Period
    private let minute = 60.0
    private var start: Date { period.interval.start }
    private var end: Date { period.interval.end }

    init() throws {
        records = try RecordsDatabase()
        period = Period(.day, containing: base, calendar: .medata(zone: try #require(TimeZone(identifier: "UTC"))))
    }

    // MARK: graphData (11.1, 11.6, 11.12)

    @Test func everyReadingOfThePeriodIsReturnedInTimeOrder() throws {
        // One a minute for the whole day, written newest first, and one on each side of the day.
        let times = (0..<1440).map { start + Double($0) * minute }
        try records.insert(times.reversed().map { reading(at: $0, value: 5) })
        try records.insert([reading(at: start - 0.001), reading(at: end)])
        try records.insert([reading("bgl", at: base + 30, value: 7.1), reading("bgl", at: base, value: 6.2)])

        let data = try data()

        #expect(data.cgm.map(\.time) == times, "none is thinned, and the period is half-open")
        #expect(data.bgl == [GraphData.Point(time: base, value: 6.2), GraphData.Point(time: base + 30, value: 7.1)])
    }

    @Test func mealsAndIntakesAreReadTogetherWithOrWithoutAValue() throws {
        let meal = try records.insert(draft(.meal, at: base + 60, value: 47))
        let unestimated = try records.insert(draft(.meal, at: base + 120))
        let intake = try records.insert(draft(.intake, at: base, value: 30, mark: "manual"))
        try records.insert(draft(.intake, at: end, value: 99, mark: "manual"))

        let carbohydrates = try data().carbohydrates

        #expect(carbohydrates == [
            GraphData.Carbohydrate(id: intake.id, time: base, value: 30),
            GraphData.Carbohydrate(id: meal.id, time: base + 60, value: 47),
            GraphData.Carbohydrate(id: unestimated.id, time: base + 120, value: nil),
        ])
    }

    @Test func dosesAreReadWithTheirUnitsAndKind() throws {
        try records.insert(draft(.insulin, at: base + 60, value: 20, kind: "basal", mark: "manual"))
        try records.insert(draft(.insulin, at: base, value: 12, kind: "bolus", mark: "manual"))
        // The 24 hours before the period are read too: a basal dose lasts that long.
        try records.insert(draft(.insulin, at: start - 24 * 3600, value: 18, kind: "basal", mark: "manual"))
        try records.insert(draft(.insulin, at: start - 24 * 3600 - 1, value: 3, kind: "basal", mark: "manual"))
        try records.insert(draft(.insulin, at: end, value: 3, kind: "bolus", mark: "manual"))
        // Another module may store a dose with no value; it is not read as 0 units.
        try records.insert(draft(.insulin, at: base + 120, kind: "bolus"))

        #expect(try data().insulin == [
            GraphData.Dose(time: start - 24 * 3600, units: 18, kind: "basal"),
            GraphData.Dose(time: base, units: 12, kind: "bolus"),
            GraphData.Dose(time: base + 60, units: 20, kind: "basal"),
            GraphData.Dose(time: base + 120, units: nil, kind: "bolus"),
        ])
    }

    /// An activity's time is when it ended (7.4), and it lasts 999 minutes at most.
    @Test func anActivityThatEndsAfterThePeriodIsFound() throws {
        try records.insert(draft(.activity, at: start - 1, value: 30, kind: "walk", mark: "manual"))
        try records.insert(draft(.activity, at: base, kind: "gym", mark: "manual"))
        try records.insert(draft(.activity, at: end + 30 * minute, value: 45, kind: "run", mark: "manual"))
        // The last millisecond that can still reach into the period; `end` is 16 hours after `base`.
        let last = ms((16 * 60 + 999) * 60_000 - 1)
        try records.insert(draft(.activity, at: last, value: 999, kind: "cycle", mark: "manual"))
        try records.insert(draft(.activity, at: end + 999 * minute, value: 999, kind: "swim", mark: "manual"))

        #expect(try data().activities == [
            GraphData.Activity(time: base, minutes: nil),
            GraphData.Activity(time: end + 30 * minute, minutes: 45),
            GraphData.Activity(time: last, minutes: 999),
        ])
    }

    @Test func theDayListHoldsMealsIntakesAndDosesNewestFirst() throws {
        let intake = try records.insert(draft(.intake, at: base, value: 30, mark: "manual"))
        let meal = try records.insert(draft(.meal, at: base + 120, value: 47))
        let dose = try records.insert(draft(.insulin, at: base + 60, value: 12, kind: "bolus", mark: "manual"))
        let second = try records.insert(draft(.insulin, at: base + 60, value: 2, kind: "bolus", mark: "manual"))
        try records.insert(draft(.activity, at: base, value: 45, kind: "walk", mark: "manual"))
        try records.insert(draft(.intake, at: end, value: 5, mark: "manual"))
        try records.insert([reading("bgl")])

        #expect(try data(withDayList: true).dayList == [meal, second, dose, intake])
        #expect(try data().dayList.isEmpty)
    }

    /// Both glucose series are answered from the index alone (11.14).
    @Test func theGlucoseReadsUseTheirIndexAsACoveringIndex() throws {
        let plan = try records.read { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(EventLog.graphReadingsSQL)", arguments: ["cgm", 0, 1])
                .map { $0["detail"] as String }
                .joined(separator: "; ")
        }
        #expect(plan.contains("USING COVERING INDEX reading_kind_time"), "\(plan)")
        #expect(!plan.contains("SCAN"), "\(plan)")
        #expect(!plan.contains("TEMP B-TREE"), "\(plan)")
        #expect(!EventLog.graphReadingsSQL.localizedCaseInsensitiveContains("group by"))
    }

    // MARK: The cgm line (11.1, 11.2)

    @Test func aGapOfExactlyFifteenMinutesJoinsAndAMillisecondMoreBreaks() {
        let joined = build(GraphData(cgm: points(base, base + 15 * minute)))
        #expect(joined.cgm.map(\.count) == [2])

        let broken = build(GraphData(cgm: points(base, ms(15 * 60_000 + 1))))
        #expect(broken.cgm.map(\.count) == [1, 1])
    }

    @Test func aReadingWithAGapOnBothSidesIsASegmentOfOne() {
        let times = [0, 1, 2, 30, 60, 61].map { base + $0 * minute }
        let output = build(GraphData(cgm: times.map { GraphData.Point(time: $0, value: 6) }))
        #expect(output.cgm.map(\.count) == [3, 1, 2])
        #expect(output.cgm[1].first?.time == base + 30 * minute)
    }

    @Test func theLineHoldsOneElementForEachReading() {
        // A month of minutes at their own values, with a gap every 100 readings.
        let readings = (0..<45_000).map {
            GraphData.Point(time: base + Double($0) * minute + Double($0 / 100) * 3600, value: 4 + Double($0 % 70) / 10)
        }
        let output = build(GraphData(cgm: readings))
        #expect(output.cgm.count == 450)
        #expect(output.cgm.flatMap { $0 } == readings, "each at its own time and value")
    }

    // MARK: bgl (11.3)

    @Test func bglReadingsAreJoinedOnlyWhenThereAreTwoOrMore() {
        let one = build(GraphData(cgm: points(base), bgl: points(base + 60)))
        #expect(one.bgl.count == 1)
        #expect(!one.joinsBgl)
        #expect(one.cgm.map(\.count) == [1], "never part of the cgm line")

        let two = build(GraphData(bgl: points(base, base + 3600)))
        #expect(two.bgl.map(\.time) == [base, base + 3600])
        #expect(two.joinsBgl)
        #expect(two.cgm.isEmpty)

        #expect(!build(GraphData()).joinsBgl)
    }

    // MARK: Carbohydrate (11.4)

    @Test func aMealWithNoTotalGivesNoBar() {
        let (meal, intake, none) = (UUID(), UUID(), UUID())
        let output = build(GraphData(carbohydrates: [
            GraphData.Carbohydrate(id: meal, time: base, value: 47),
            GraphData.Carbohydrate(id: none, time: base + 60, value: nil),
            GraphData.Carbohydrate(id: intake, time: base + 120, value: 0),
        ]))
        #expect(output.bars == [
            GraphSeries.Bar(id: meal, time: base, grams: 47),
            GraphSeries.Bar(id: intake, time: base + 120, grams: 0),
        ])
    }

    @Test(arguments: [(nil, 50.0), (47.0, 50), (50, 50), (51, 60), (120, 120), (121.5, 130)] as [(Double?, Double)])
    func theGramsAxisReachesTheTallestBarRoundedUpToTenAndFiftyAtLeast(tallest: Double?, maximum: Double) {
        let bars = [tallest, 10].compactMap { $0 }.map { GraphData.Carbohydrate(id: UUID(), time: base, value: $0) }
        #expect(build(GraphData(carbohydrates: tallest == nil ? [] : bars)).gramsMaximum == maximum)
    }

    // MARK: Insulin (11.5)

    @Test func everyDoseIsAMarker() {
        let doses = [GraphData.Dose(time: base, units: 12, kind: "bolus"), GraphData.Dose(time: base, units: 20, kind: "basal")]
        #expect(build(GraphData(insulin: doses)).insulin == doses)
    }

    @Test func eachDoseShadesItsOwnInsulinOnBoard() {
        // Two boluses that overlap and a basal dose the period's end cuts at 16 of its 24 hours.
        let output = build(GraphData(insulin: [
            GraphData.Dose(time: base, units: 12, kind: "bolus"),
            GraphData.Dose(time: base, units: 24, kind: "basal"),
            GraphData.Dose(time: base + 180 * minute, units: 4, kind: "bolus"),
        ]))
        #expect(output.insulinAreas == [
            area("bolus", [(base, 12), (base + 180 * minute, 6), (base + 360 * minute, 0)]),
            area("basal", [(base, 24), (end, 8)]),
            area("bolus", [(base + 180 * minute, 4), (base + 360 * minute, 2), (base + 540 * minute, 0)]),
        ])
    }

    @Test func aDoseFromBeforeThePeriodIsAnAreaCutAtItsStartAndNoMarker() {
        let output = build(GraphData(insulin: [
            GraphData.Dose(time: start - 24 * 3600, units: 40, kind: "basal"),
            GraphData.Dose(time: start - 12 * 3600, units: 20, kind: "basal"),
            GraphData.Dose(time: start - 360 * minute, units: 30, kind: "bolus"),
            GraphData.Dose(time: start - 270 * minute, units: 8, kind: "bolus"),
        ]))
        #expect(output.insulin.isEmpty)
        #expect(output.insulinAreas == [
            area("basal", [(start, 10), (start + 12 * 3600, 0)]),
            area("bolus", [(start, 2), (start + 90 * minute, 0)]),
        ])
        #expect(output.unitsMaximum == 20, "a dose used up before the period sets no scale")
    }

    @Test func aDoseWithNoValueIsAMarkerAndNoArea() {
        let dose = GraphData.Dose(time: base, units: nil, kind: "bolus")
        let output = build(GraphData(insulin: [dose]))
        #expect(output.insulin == [dose])
        #expect(output.insulinAreas.isEmpty)
    }

    @Test(arguments: [([], 10), ([4], 10), ([10], 10), ([12, 22, 6], 22)] as [([Double], Double)])
    func theUnitsScaleReachesTheGreatestDoseAndTenAtLeast(units: [Double], maximum: Double) {
        let output = build(GraphData(insulin: units.map { GraphData.Dose(time: base, units: $0, kind: "bolus") }))
        #expect(output.unitsMaximum == maximum)
        #expect(output.glucoseMaximum == 10, "the glucose axis does not follow the doses")
    }

    // MARK: Activity (11.6)

    @Test func anActivityIsASpanEndingAtItsTimeAndAsLongAsItsDuration() {
        let output = build(GraphData(activities: [GraphData.Activity(time: base, minutes: 45)]))
        #expect(output.activitySpans == [DateInterval(start: base - 45 * minute, end: base)])
        #expect(output.activityMarkers.isEmpty)
    }

    @Test func aSpanIsCutAtBothEdgesOfThePeriod() {
        let output = build(GraphData(activities: [
            GraphData.Activity(time: start + 10 * minute, minutes: 60),
            GraphData.Activity(time: end + 30 * minute, minutes: 45),
            // Longer than the period on both sides.
            GraphData.Activity(time: end + 10 * minute, minutes: 24 * 60 + 20),
        ]))
        #expect(output.activitySpans == [
            DateInterval(start: start, end: start + 10 * minute),
            DateInterval(start: end - 15 * minute, end: end),
            DateInterval(start: start, end: end),
        ])
    }

    @Test func aSpanWithNothingInsideThePeriodIsDropped() {
        let output = build(GraphData(activities: [
            GraphData.Activity(time: end + 60 * minute, minutes: 60),
            GraphData.Activity(time: end + 60 * minute, minutes: 30),
            GraphData.Activity(time: start, minutes: 30),
        ]))
        #expect(output.activitySpans.isEmpty)
    }

    @Test func anActivityWithNoDurationIsAMarkerAtItsTime() {
        let output = build(GraphData(activities: [
            GraphData.Activity(time: base, minutes: nil),
            GraphData.Activity(time: start, minutes: nil),
            GraphData.Activity(time: end, minutes: nil),
        ]))
        #expect(output.activityMarkers == [base, start])
        #expect(output.activitySpans.isEmpty)
    }

    // MARK: Target range and the glucose axis (11.7, 11.9)

    @Test func theTargetRangeIsPassedThrough() {
        #expect(build(GraphData(), target: 3.9...10).target == 3.9...10)
        #expect(build(GraphData(), target: nil).target == nil)
    }

    /// Automatic: the greater of the highest reading and the target's upper bound, rounded up to
    /// the next even whole number.
    @Test(arguments: [
        ([], 10.0), ([6.2], 10), ([10.0], 10), ([10.1], 12), ([11.9, 4], 12), ([12.0], 12), ([13.5], 14), ([27.3], 28),
    ] as [([Double], Double)])
    func theAutomaticAxisReachesTheHighestReadingOrTheTarget(values: [Double], maximum: Double) {
        let readings = values.map { GraphData.Point(time: base, value: $0) }
        #expect(build(GraphData(cgm: readings), target: 3.9...10).glucoseMaximum == maximum)
        #expect(build(GraphData(bgl: readings), target: 3.9...10).glucoseMaximum == maximum, "bgl readings count too")
    }

    @Test func theAutomaticAxisFollowsTheTargetsUpperBound() {
        #expect(build(GraphData(cgm: points(base)), target: 4...12.5).glucoseMaximum == 14)
        // With no target the readings alone set it.
        #expect(build(GraphData(cgm: [GraphData.Point(time: base, value: 6.2)]), target: nil).glucoseMaximum == 8)
    }

    @Test func aFixedAxisPlotsAReadingAboveItAtItsTopEdge() {
        let data = GraphData(
            cgm: [4.0, 12, 12.1, 25].map { GraphData.Point(time: base, value: $0) },
            bgl: [GraphData.Point(time: base, value: 19.5), GraphData.Point(time: base + 60, value: 5)]
        )
        let output = build(data, axis: .fixed(12))
        #expect(output.glucoseMaximum == 12)
        #expect(output.cgm.flatMap { $0 }.map(\.value) == [4, 12, 12, 12])
        #expect(output.bgl.map(\.value) == [12, 5])

        let automatic = build(data)
        #expect(automatic.cgm.flatMap { $0 }.map(\.value) == [4, 12, 12.1, 25], "automatic changes no value")
        #expect(automatic.glucoseMaximum == 26)
    }

    @Test func thePeriodHoldsGlucoseWhenEitherSeriesHasAReading() {
        #expect(!build(GraphData(carbohydrates: [GraphData.Carbohydrate(id: UUID(), time: base, value: 30)])).hasGlucose)
        #expect(build(GraphData(cgm: points(base))).hasGlucose)
        #expect(build(GraphData(bgl: points(base))).hasGlucose)
    }

    // MARK: Helpers

    private func data(withDayList: Bool = false) throws -> GraphData {
        try records.read { try log.graphData(for: period, withDayList: withDayList, in: $0) }
    }

    private func build(
        _ data: GraphData, axis: GlucoseAxis = .automatic, target: ClosedRange<Double>? = 3.9...10
    ) -> GraphSeries.Output {
        GraphSeries.build(data, period: period, axis: axis, target: target) { kind in
            // Straight falls, which are simple to check; the app hands in dosing's own.
            let minutes = kind == .basal ? 1440.0 : 360
            return InsulinFall(minutes: minutes, step: kind == .basal ? minutes : 180) { 1 - $0 / minutes }
        }
    }

    private func area(_ kind: String, _ points: [(Date, Double)]) -> GraphSeries.InsulinArea {
        GraphSeries.InsulinArea(kind: kind, points: points.map { GraphSeries.InsulinArea.Point(time: $0.0, units: $0.1) })
    }

    private func points(_ times: Date...) -> [GraphData.Point] {
        times.map { GraphData.Point(time: $0, value: 6.2) }
    }
}
