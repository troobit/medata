import Navigation
import Records
import SwiftUI
import Tokens

/// The entry sheet (records 2, 8.1). It opens in the mode its opener names and offers a menu that
/// switches mode through the router. Opened on a stored record, it shows only that record's form,
/// with no mode menu, preset list or preset action. Closing it without saving writes nothing (8.5).
struct EntryPage: View {
    let configuration: EntryConfiguration
    let context: EntryContext
    /// The surface the sheet is presented as, whose held-work flag the forms set (platform 6.10).
    let surface: Surface

    @Environment(AppRouter.self) private var router

    var body: some View {
        form
            .navigationTitle(Self.title(configuration.mode))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if configuration.editing == nil {
                    ToolbarItem(placement: .principal) { modeMenu }
                }
            }
    }

    @ViewBuilder
    private var form: some View {
        let time = configuration.time
        switch configuration.mode {
        case .intake:
            IntakePage(time: time, context: context, reportWork: reportWork)
        case .carbohydrate:
            CarbohydrateForm(editing: configuration.editedEvent, time: time, context: context, reportWork: reportWork)
        case .insulin:
            InsulinForm(editing: configuration.editedEvent, time: time, context: context, reportWork: reportWork)
        case .glucose:
            GlucoseForm(editing: configuration.editedReading, time: time, context: context, reportWork: reportWork)
        case .activity:
            ActivityForm(editing: configuration.editedEvent, time: time, context: context, reportWork: reportWork)
        }
    }

    /// The four modes; carbohydrate opens on the preset list (2.1, 3.1).
    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: Binding { menuMode } set: { router.setEntryMode($0) }) {
                ForEach([EntryMode.intake, .insulin, .glucose, .activity], id: \.self) { mode in
                    Text(Self.title(mode)).tag(mode)
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(Self.title(configuration.mode))
                    .font(.headline)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
            }
        }
        .accessibilityIdentifier("EntryModeMenu")
    }

    /// The menu's item for the mode showing: both views of carbohydrate mode are its one item.
    private var menuMode: EntryMode {
        configuration.mode == .carbohydrate ? .intake : configuration.mode
    }

    private func reportWork(_ holds: Bool) {
        router.setHoldsWork(holds, for: surface)
    }

    static func title(_ mode: EntryMode) -> String {
        switch mode {
        case .intake, .carbohydrate: "Carbohydrate"
        case .insulin: "Insulin"
        case .glucose: "Glucose"
        case .activity: "Activity"
        }
    }
}

extension View {
    /// Pins a form's save controls to the bottom of the sheet, above the number pad while it shows
    /// (`visual/components.md`, Sheet save).
    func entrySaveBar<Controls: View>(@ViewBuilder _ controls: () -> Controls) -> some View {
        safeAreaInset(edge: .bottom) {
            VStack(spacing: Spacing.s) {
                controls()
            }
            .padding(.horizontal, Spacing.m)
            .padding(.bottom, Spacing.s)
        }
    }
}
