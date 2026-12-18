import Foundation
import Testing
@testable import Records

/// The save labels of the entry sheet, the rows of Records and the Graph's words (3.3, 3.4, 5.3,
/// 9.1, 9.3, 11.5, 11.10; records design, Entry sheet, Timeline and Graph).
struct EventTextTests {
    @Test func carbohydrateLabels() {
        #expect(EventText.saveLabel(carbs: 62, alcohol: nil) == "Save 62 g")
        #expect(EventText.saveLabel(carbs: 17, alcohol: 2.2) == "Save 17 g · 2.2 std")
        #expect(EventText.saveLabel(carbs: 0, alcohol: 3) == "Save 0 g · 3.0 std")
        #expect(EventText.saveLabel(carbs: nil, alcohol: 2.2) == "Save")
        #expect(EventText.saveAndAddPresetLabel(carbs: 62, alcohol: nil) == "Save 62 g and add preset")
        #expect(EventText.saveAndAddPresetLabel(carbs: 17, alcohol: 2.2) == "Save 17 g · 2.2 std and add preset")
    }

    @Test func insulinGlucoseAndActivityLabels() {
        #expect(EventText.saveLabel(units: 12, kind: "bolus") == "Save 12 U bolus")
        #expect(EventText.saveLabel(units: nil, kind: "basal") == "Save")
        #expect(EventText.saveLabel(glucose: 6.2) == "Save 6.2 mmol/L")
        #expect(EventText.saveLabel(glucose: 12) == "Save 12.0 mmol/L")
        #expect(EventText.saveLabel(activity: .walk, minutes: nil) == "Save Walk")
        #expect(EventText.saveLabel(activity: .walk, minutes: 45) == "Save Walk 45 min")
        #expect(EventText.saveLabel(activity: .waterPolo, minutes: 60) == "Save Water polo 60 min")
    }

    @Test func everyActivityKindHasAName() {
        #expect(ActivityKind.allCases.map(EventText.name) == ["Swim", "Water polo", "Cycle", "Run", "Walk", "Gym", "Other"])
        #expect(EventText.insulinKind("bolus") == "Bolus" && EventText.insulinKind("basal") == "Basal")
    }

    /// A deletion's confirmation: the action and the count, singular for one (10.6).
    @Test func theDeleteLabelNamesTheCount() {
        #expect(EventText.deleteLabel(count: 1) == "Delete 1 Record")
        #expect(EventText.deleteLabel(count: 31) == "Delete 31 Records")
        #expect(EventText.deleteLabel(count: 0) == "Delete 0 Records")
        #expect(EventText.deleteLabel(count: 1_020_000) == "Delete 1,020,000 Records")
    }

    // MARK: Rows (9.1, 9.3)

    private func event(_ type: EventType, value: Double?, kind: String? = nil, mark: String? = nil, detail: Detail = [:]) -> Event {
        Event(
            seq: 1, id: UUID(), type: type, time: .now, zone: "Europe/Dublin", zoneOffset: 0, value: value, kind: kind, mark: mark,
            detail: detail
        )
    }

    private func reading(_ kind: String, value: Double) -> Reading {
        Reading(seq: 1, time: .now, value: value, kind: kind, mark: "manual", zone: "Europe/Dublin", zoneOffset: 0)
    }

    @Test func theValueLineOfEachType() {
        let meal = event(.meal, value: 47, detail: ["plate_g": .number(214), "foods": .array([.string("rice")])])
        #expect(EventText.valueLine(meal) == "47 g carbs · ≈ 214 g")
        #expect(EventText.valueLine(event(.intake, value: 30, mark: "manual")) == "30 g · manual")
        let pint = event(.intake, value: 17, mark: "quick add", detail: ["alcohol_std": .number(2.2), "protein_g": .number(1)])
        #expect(EventText.valueLine(pint) == "17 g · 2.2 std · quick add")
        #expect(EventText.valueLine(event(.insulin, value: 12, kind: "bolus", mark: "manual")) == "12 U · Bolus")
        #expect(EventText.valueLine(event(.insulin, value: 20, kind: "basal", mark: "manual")) == "20 U · Basal")
        #expect(EventText.valueLine(event(.activity, value: 45, kind: "walk", mark: "manual")) == "Walk 45 min")
        #expect(EventText.valueLine(event(.activity, value: nil, kind: "water polo", mark: "manual")) == "Water polo")
        #expect(EventText.valueLine(reading("cgm", value: 6.2)) == "6.2 mmol/L · cgm")
        #expect(EventText.valueLine(reading("bgl", value: 12)) == "12.0 mmol/L · bgl")
        #expect(EventText.glucose(6.2) == "6.2 mmol/L")
    }

    /// A meal with no total or no plate mass shows no figure in its place (estimation 5.7).
    @Test func aMealShowsOnlyTheFiguresItHas() {
        #expect(EventText.valueLine(event(.meal, value: nil, detail: ["plate_g": .number(214)])) == "≈ 214 g")
        #expect(EventText.valueLine(event(.meal, value: 47)) == "47 g carbs")
        #expect(EventText.valueLine(event(.meal, value: nil)) == "")
    }

    @Test func aRunGivesItsCountAndItsFirstAndLastTimes() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let first = Date(timeIntervalSince1970: 1_787_652_000)       // 25 Aug 2026, 11:00 in Dublin (UTC+1)
        let last = first + 2 * 3600 + 5 * 60
        #expect(EventText.runLine(count: 31) == "cgm · 31 readings")
        #expect(EventText.timeSpan(first: first, last: last, zone: dublin) == "25 Aug 2026, 11:00 – 13:05")
    }

    /// `en_IE`, medium date and short time, in the zone given (visual/pages/records.md).
    @Test func dateAndTimeAreEnIEInTheGivenZone() throws {
        let instant = Date(timeIntervalSince1970: 1_787_662_920)     // 2026-08-25 13:02 UTC
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let kolkata = try #require(TimeZone(identifier: "Asia/Kolkata"))
        #expect(EventText.dateTime(instant, zone: dublin) == "25 Aug 2026, 14:02")
        #expect(EventText.dateTime(instant, zone: kolkata) == "25 Aug 2026, 18:32")
        #expect(EventText.dateTime(instant - 120, zone: dublin) == "25 Aug 2026, 14:00")
        // The minute is padded and the hour is not, as en_IE's short time writes it.
        #expect(EventText.dateTime(Date(timeIntervalSince1970: 1_767_229_500), zone: dublin) == "1 Jan 2026, 1:05")
    }

    // MARK: Graph (11.5, 11.8, 11.10)

    @Test func theGraphsUnitsAndTargetRange() {
        #expect(EventText.units(12) == "12 U")
        #expect(EventText.glucoseRange(3.9 ... 10.0) == "3.9–10.0 mmol/L")
    }

    /// The period showing: `en_IE` in the period's calendar.
    @Test func eachPeriodHasATitle() throws {
        let calendar = Calendar.medata(zone: try #require(TimeZone(identifier: "Europe/Dublin")))
        let wednesday = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 14, hour: 12)))
        #expect(EventText.title(Period(.day, containing: wednesday, calendar: calendar)) == "Wed 14 Jan 2026")
        #expect(EventText.title(Period(.week, containing: wednesday, calendar: calendar)) == "12 Jan – 18 Jan 2026")
        #expect(EventText.title(Period(.month, containing: wednesday, calendar: calendar)) == "January 2026")

        let yearEnd = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31)))
        #expect(EventText.title(Period(.week, containing: yearEnd, calendar: calendar)) == "28 Dec – 3 Jan 2027")
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        #expect(EventText.title(Period(.day, containing: midnight, calendar: calendar)) == "Sun 29 Mar 2026")
    }
}
