import Navigation
import Records
import SwiftUI

/// The entry sheet (records 2.1): the form of its mode, and the menu that switches to another.
/// `RootTabs` presents it for the router's entry surface; Records presents it to edit a record,
/// when it shows that record's form and no menu (8.1).
struct EntryPage: View {
    let configuration: EntryConfiguration
    let services: EntryServices
    /// The mode menu's choice; the presenter gives it to the router.
    var setMode: (EntryMode) -> Void = { _ in }
    /// The time the preset list shows as `Enter amount` leaves it, nil where it shows none; the
    /// presenter gives it to the amount form (dosing 15.3).
    var setTime: (Date?) -> Void = { _ in }
    /// Whether the form holds unsaved input; the presenter gives it to the router (platform 6.10).
    var holdsWork: (Bool) -> Void = { _ in }

    var body: some View {
        form
            .noteScreen("Entry/\(configuration.mode)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if configuration.showsModeMenu {
                    ToolbarItem(placement: .principal) { modeMenu }
                }
            }
    }

    @ViewBuilder
    private var form: some View {
        switch configuration.mode {
        case .intake:
            IntakePage(configuration: configuration, services: services) { time in
                setTime(time)
                setMode(.carbohydrate)
            }
        case .carbohydrate:
            CarbohydrateEntryForm(configuration: configuration, services: services, holdsWork: holdsWork)
        case .insulin:
            InsulinEntryForm(configuration: configuration, services: services, holdsWork: holdsWork)
        case .glucose:
            GlucoseEntryForm(configuration: configuration, services: services, holdsWork: holdsWork)
        case .activity:
            ActivityEntryForm(configuration: configuration, services: services, holdsWork: holdsWork)
        }
    }

    /// The four modes. Carbohydrate opens on the preset list (3.1).
    static let modes: [(title: String, mode: EntryMode)] = [
        ("Carbohydrate", .intake), ("Insulin", .insulin), ("Glucose", .glucose), ("Activity", .activity),
    ]

    /// The menu item that stands for a mode: the preset list and the amount form are both carbohydrate.
    static func menuItem(for mode: EntryMode) -> EntryMode {
        mode == .carbohydrate ? .intake : mode
    }

    private var modeMenu: some View {
        let shown = Self.menuItem(for: configuration.mode)
        return Menu(Self.modes.first { $0.mode == shown }?.title ?? "") {
            Picker("Mode", selection: Binding(get: { shown }, set: { setMode($0) })) {
                ForEach(Self.modes, id: \.mode) { item in
                    Text(item.title).tag(item.mode)
                }
            }
        }
        .accessibilityIdentifier("EntryModeMenu")
    }
}
