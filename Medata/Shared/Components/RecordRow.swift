import Records
import SwiftUI
import Tokens

/// One record's symbol, value line, and date and time (records 9.1). Records and the Graph's Day
/// list both show it. `value` draws the value itself, so a glucose reading's can be the shared
/// element in its status colour (9.9).
struct RecordRow<Value: View>: View {
    let symbol: RecordSymbol
    /// The word beside the value: `manual`, `Bolus`, `cgm`.
    let note: String?
    let time: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol.name)
                .foregroundStyle(symbol.tint)
                .frame(width: Spacing.l)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    value()
                        .font(.row)
                        .foregroundStyle(Color.textPrimary)
                    if let note {
                        Text(note)
                            .font(.secondaryValue)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
                Text(time)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension RecordRow where Value == Text {
    init(symbol: RecordSymbol, line: EventText.ValueLine, time: String) {
        self.init(symbol: symbol, note: line.note, time: time) { Text(line.value) }
    }
}

extension RecordRow where Value == EventValue {
    init(_ event: Event) {
        self.init(symbol: RecordSymbol(event), note: EventText.valueLine(event).note, time: EventText.dateTime(event.time)) {
            EventValue(event: event)
        }
    }
}

/// An event's value line; a meal's is followed by its markers, read from the event's `detail` keys
/// `corrected` and `tag`, which meal detail's total also shows (estimation 11.5).
struct EventValue: View {
    let event: Event

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(EventText.valueLine(event).value)
            if event.type == .meal {
                MealMarkers(corrected: event.detail["corrected"] == .bool(true), tag: tag)
            }
        }
    }

    private var tag: String? {
        guard case .string(let tag) = event.detail["tag"] else { return nil }
        return tag
    }
}

/// The symbol of a record's type and its colour (visual/pages/records.md).
struct RecordSymbol {
    let name: String
    let tint: Color

    init(_ event: Event) {
        switch event.type {
        case .meal: self.init(name: "fork.knife", tint: .seriesCarbs)
        case .intake: self.init(name: "carrot", tint: .seriesCarbs)
        case .insulin: self.init(name: "syringe", tint: event.kind == InsulinKind.basal.rawValue ? .seriesInsulinBasal : .seriesInsulinBolus)
        case .activity: self.init(name: "figure.walk", tint: .seriesActivity)
        default: self.init(name: "circle", tint: .textSecondary)
        }
    }

    /// A reading's, or a run's with `cgm`.
    init(readingKind kind: String) {
        self.init(name: "drop", tint: kind == RecordStream.bgl.rawValue ? .seriesGlucoseBgl : .seriesGlucose)
    }

    private init(name: String, tint: Color) {
        self.name = name
        self.tint = tint
    }
}
