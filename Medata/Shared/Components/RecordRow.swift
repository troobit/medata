import Records
import SwiftUI
import Tokens

/// One record's row: a symbol for its type, the value line below it, and its date and time
/// (records 9.1). Records and the Graph's Day list both use it.
struct RecordRow: View {
    let symbol: Symbol
    let valueLine: Text
    let time: String

    /// The type's symbol, its spoken name and its colour token, where `visual/pages/records.md`
    /// gives one.
    struct Symbol {
        let name: String
        let label: String
        var tint: Color?
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol.name)
                .foregroundStyle(symbol.tint ?? Color.textPrimary)
                .frame(width: Spacing.l)
                .accessibilityLabel(symbol.label)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                valueLine
                    .font(.row)
                Text(time)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension RecordRow {
    init(_ event: Event) {
        self.init(symbol: Self.symbol(event), valueLine: Text(EventText.valueLine(event)), time: EventText.dateTime(event.time))
    }

    /// `glucoseValue` draws the reading's value; glucose supplies one in its status colour (9.9).
    init(_ reading: Reading, glucoseValue: (Reading) -> Text) {
        let symbol = Symbol(
            name: "drop.fill", label: "Glucose", tint: reading.kind == "bgl" ? Color.seriesGlucoseBgl : Color.seriesGlucose
        )
        self.init(symbol: symbol, valueLine: Text("\(glucoseValue(reading)) · \(reading.kind)"), time: EventText.dateTime(reading.time))
    }

    /// A collapsed run carries no status colour (9.9).
    init(_ run: Run) {
        self.init(
            symbol: Symbol(name: "drop.fill", label: "Glucose", tint: Color.seriesGlucose),
            valueLine: Text(EventText.runLine(count: run.count)), time: EventText.timeSpan(first: run.first, last: run.last)
        )
    }

    /// The value of a reading with no status colour, until glucose supplies its own. Nonisolated, as
    /// it is a default argument and pure.
    nonisolated static func plainGlucose(_ reading: Reading) -> Text {
        Text(EventText.glucose(reading.value))
    }

    private static func symbol(_ event: Event) -> Symbol {
        switch event.type {
        case .meal: Symbol(name: "fork.knife", label: "Meal")
        case .intake: Symbol(name: "takeoutbag.and.cup.and.straw", label: "Carbs")
        case .insulin:
            Symbol(name: "syringe.fill", label: "Insulin", tint: event.kind == "basal" ? Color.seriesInsulinBasal : Color.seriesInsulinBolus)
        case .activity: Symbol(name: "figure.run", label: "Activity", tint: Color.seriesActivity)
        default: Symbol(name: "circle", label: event.type.rawValue)
        }
    }
}
