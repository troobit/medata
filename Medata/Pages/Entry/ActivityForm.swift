import Foundation
import Records
import SwiftUI

/// Activity mode: a new activity, or a stored one being changed (records 7, 8).
@Observable
final class ActivityEntry {
    var kind: ActivityKind
    var minutes: NumberEntry
    var time: EntryTime
    let editing: Event?
    private let openingKind: ActivityKind
    private let openingMinutes: NumberEntry
    private let context: EntryContext

    /// A new activity opens on the kind of the latest stored `manual` activity, or walk (7.2).
    init(editing: Event?, time: Date?, context: EntryContext) {
        let kind: ActivityKind
        if let editing {
            kind = editing.kind.flatMap(ActivityKind.init(rawValue:)) ?? .other
        } else {
            let log = context.log
            kind = (try? log.storage.database.read { try log.lastManualActivityKind(in: $0) }) ?? .walk
        }
        let minutes = NumberEntry(decimals: 0, maximum: HandEntry.minutes.upperBound, prefilled: editing?.value.map { Int($0.rounded()) })
        self.kind = kind
        openingKind = kind
        self.minutes = minutes
        openingMinutes = minutes
        self.time = EntryTime(fixed: editing?.time ?? time, now: context.now())
        self.editing = editing
        self.context = context
    }

    var holdsWork: Bool { kind != openingKind || minutes != openingMinutes || time.touched }
    var canSave: Bool { (try? draft()) != nil }
    var saveLabel: String { EventText.saveLabel(activity: kind, minutes: minutes.scaled) }

    /// Writes an activity marked `manual` ending at its time, or changes the one being edited (7.3, 7.4, 8.2).
    func save() async throws {
        let draft = try draft()
        let log = context.log
        if let editing {
            let edited = HandEntry.edit(editing, to: draft)
            try await context.write { try log.update(edited, in: $0) }
        } else {
            _ = try await context.write { try log.insert(draft, in: $0) }
        }
    }

    private func draft() throws -> EventDraft {
        let now = context.now()
        return try HandEntry.activity(kind: kind, minutes: minutes.scaled, time: time.saved(now: now), now: now)
    }
}

struct ActivityForm: View {
    @State private var model: ActivityEntry
    private let reportWork: (Bool) -> Void

    init(editing: Event?, time: Date?, context: EntryContext, reportWork: @escaping (Bool) -> Void) {
        _model = State(initialValue: ActivityEntry(editing: editing, time: time, context: context))
        self.reportWork = reportWork
    }

    var body: some View {
        Form {
            Section {
                Picker("Activity", selection: $model.kind) {
                    ForEach(ActivityKind.allCases, id: \.self) { kind in
                        Text(EventText.name(kind)).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("ActivityKind")
                NumberField("Duration", unit: "min", entry: $model.minutes)
                    .accessibilityIdentifier("ActivityMinutes")
            }
            Section {
                EntryTimeRow(time: $model.time)
            }
        }
        .accessibilityIdentifier("EntryPage-activity")
        .entrySaveBar {
            SaveButton(model.saveLabel) { try await model.save() }
                .disabled(!model.canSave)
        }
        .onChange(of: model.holdsWork, initial: true) { reportWork(model.holdsWork) }
    }
}
