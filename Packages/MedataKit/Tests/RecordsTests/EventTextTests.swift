import Foundation
import Testing
@testable import Records

/// The value line and the date and time of a row (records 9.1; visual/pages/records.md).
struct EventTextTests {
    private let records: RecordsDatabase

    init() throws {
        records = try RecordsDatabase()
    }

    @Test func aDeleteConfirmationNamesTheCountWithTheNounSingularForOne() {
        #expect(EventText.deleteLabel(count: 1) == "Delete 1 Record")
        #expect(EventText.deleteLabel(count: 0) == "Delete 0 Records")
        #expect(EventText.deleteLabel(count: 31) == "Delete 31 Records")
    }

    @Test func eachTypeHasItsValueLine() throws {
        let lines: [(EventDraft, String, String?)] = [
            (draft(.meal, value: 47, detail: ["plate_g": .number(214), "foods": .array([.string("Rice")])]), "47 g carbs · ≈ 214 g", nil),
            (draft(.meal, detail: ["plate_g": .number(214)]), "≈ 214 g", nil),
            (draft(.meal, value: 47), "47 g carbs", nil),
            (draft(.meal), "Meal", nil),
            (draft(.intake, value: 30, mark: "manual"), "30 g", "manual"),
            (draft(.intake, value: 17, mark: "quick add", detail: ["alcohol_std": .number(2.2)]), "17 g · 2.2 std", "quick add"),
            (draft(.intake, value: 0, mark: "manual", detail: ["alcohol_std": .number(1)]), "0 g · 1.0 std", "manual"),
            (draft(.insulin, value: 12, kind: "bolus"), "12 U", "Bolus"),
            (draft(.insulin, value: 20, kind: "basal"), "20 U", "Basal"),
            (draft(.activity, value: 45, kind: "walk", mark: "manual"), "Walk 45 min", nil),
            (draft(.activity, kind: "water polo", mark: "manual"), "Water polo", nil),
        ]
        for (draft, value, note) in lines {
            let event = try records.insert(draft)
            #expect(EventText.valueLine(event) == EventText.ValueLine(value: value, note: note))
        }
    }

    @Test func aReadingsValueLineHasOneDecimalAndItsKind() throws {
        let readings = try records.insert([reading("cgm", value: 6.2), reading("bgl", value: 12)])
        #expect(EventText.valueLine(readings[0]) == EventText.ValueLine(value: "6.2 mmol/L", note: "cgm"))
        #expect(EventText.valueLine(readings[1]) == EventText.ValueLine(value: "12.0 mmol/L", note: "bgl"))
    }

    @Test func aRunGivesItsCountAndItsFirstAndLastTimes() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Dublin"))
        let run = Run(seqs: Array(1...31), first: base + 3 * 3600 + 600, last: base + 5 * 3600 + 2100, isOpen: false)
        #expect(EventText.valueLine(run) == EventText.ValueLine(value: "cgm · 31 readings", note: nil))
        #expect(EventText.dateTimes(of: run, zone: zone) == "15 Jan 2027, 11:10 – 13:35")
    }

    @Test func aDateAndTimeIsMediumDateAndShortTimeInTheGivenZone() throws {
        let dublin = try #require(TimeZone(identifier: "Europe/Dublin"))
        let sydney = try #require(TimeZone(identifier: "Australia/Sydney"))
        let time = Date(milliseconds: 1_787_664_720_000)   // 2026-08-25 13:32 UTC
        #expect(EventText.dateTime(time, zone: dublin) == "25 Aug 2026, 14:32")
        #expect(EventText.dateTime(time, zone: sydney) == "25 Aug 2026, 23:32")
        #expect(EventText.dateTime(base - 7 * 3600 - 1800, zone: dublin) == "15 Jan 2027, 00:30")
        #expect(EventText.dateTime(base + 6 * 3600, zone: dublin) == "15 Jan 2027, 14:00")
        #expect(EventText.dateTime(base - 8 * 3600 + 5 * 60, zone: dublin) == "15 Jan 2027, 00:05")
    }

    @Test func theGraphsWords() {
        #expect(EventText.units(12) == "12 U")
        #expect(EventText.targetRange(3.9...10) == "3.9–10.0 mmol/L")
    }

    // MARK: What Siri says (voice 1.3, 4.1, 4.2)

    @Test func aRecordIsSaidWithItsValuesAndTimeInTheGivenZone() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Dublin"))
        let time = base + 6 * 3600 + 300   // 14:05 in Dublin
        let named: Detail = ["food": .string("A pint"), "alcohol_std": .number(2.2)]
        let lines: [(EventDraft, String)] = [
            (draft(.insulin, at: time, value: 4, kind: "bolus", mark: "manual"), "4 units bolus, 14:05"),
            (draft(.insulin, at: time, value: 12, kind: "basal", mark: "manual"), "12 units basal, 14:05"),
            (draft(.insulin, at: time, value: 1, kind: "bolus", mark: "manual"), "1 unit bolus, 14:05"),
            (draft(.intake, at: time, value: 40, mark: "manual"), "40 g carbohydrate, 14:05"),
            (draft(.intake, at: time, value: 17, mark: "quick add", detail: named), "A pint: 17 g carbohydrate, quick add"),
            // A tap on a preset holds no name, and a figure stated for a food is no quick add.
            (draft(.intake, at: time, value: 17, mark: "quick add"), "17 g carbohydrate, 14:05"),
            (draft(.intake, at: time, value: 40, mark: "manual", detail: ["food": .string("Lasagne")]), "40 g carbohydrate, 14:05"),
            (draft(.activity, at: time, value: 30, kind: "walk", mark: "manual"), "Walk, 30 min, 14:05"),
            (draft(.activity, at: time, kind: "swim", mark: "manual"), "Swim, 14:05"),
        ]
        for (draft, line) in lines {
            #expect(EventText.spoken(try records.insert(draft), zone: zone) == line)
        }
    }

    @Test func aReadingIsSaidWithItsUnitAndTime() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Dublin"))
        let readings = try records.insert([
            reading("bgl", at: base + 6 * 3600 + 300, value: 6.4), reading("bgl", at: base + 6 * 3600 + 300, value: 12),
        ])
        #expect(EventText.spoken(readings[0], zone: zone) == "6.4 mmol/L, 14:05")
        #expect(EventText.spoken(readings[1], zone: zone) == "12.0 mmol/L, 14:05")
    }
}
