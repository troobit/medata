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
    /// A meal's `corrected` and model tag, after its value (estimation 11.5).
    var markers = MealMarkers()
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
                    if markers.corrected { CorrectedMarker() }
                    if let tag = markers.tag { ModelTag(tag: tag) }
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

    init(_ event: Event) {
        let line = EventText.valueLine(event)
        self.init(symbol: RecordSymbol(event), note: line.note, time: EventText.dateTime(event.time), markers: MealMarkers(event)) { Text(line.value) }
    }
}

/// The symbol of a record's type and its colour (visual/pages/records.md).
struct RecordSymbol: Equatable {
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
