import Foundation
import Records

/// The preset list, apart from its view (records 3.1, 4.2–4.4).
@Observable
final class IntakeModel {
    private(set) var presets: [Preset]
    /// The time a tap writes at where the opener set one (4.3); the list shows it only then.
    private(set) var time: EntryTime
    let showsTime: Bool

    private let services: EntryServices

    init(configuration: EntryConfiguration, services: EntryServices) {
        self.services = services
        presets = services.presets.all()
        time = EntryTime(fixed: configuration.time, now: services.now())
        showsTime = configuration.time != nil
    }

    func reload() {
        presets = services.presets.all()
    }

    func pick(_ date: Date) {
        time.pick(date)
    }

    func delete(_ preset: Preset) {
        services.presets.delete(preset.id)
        reload()
    }

    /// A tap on a preset: one intake marked `quick add` with the preset's values, at that instant
    /// or at the time the sheet shows (4.3). The event holds a copy of the values and nothing
    /// that names the preset (4.5).
    @discardableResult
    func add(_ preset: Preset) async throws -> Event {
        let now = services.now()
        let draft = try HandEntry.intake(
            carbs: preset.carbs, protein: preset.protein, fat: preset.fat, alcohol: preset.alcohol,
            mark: HandEntry.quickAdd, time: time.saved(now: now), now: now
        )
        guard case .event(let event) = try await services.write(.event(draft), replacing: nil) else {
            throw EntryError.outOfRange
        }
        return event
    }
}
