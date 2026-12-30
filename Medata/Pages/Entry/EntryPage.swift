import Navigation
import Records
import SwiftUI
import Tokens
import Voice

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

    /// What the microphone heard and understood (voice section 6). Made as the page appears, and never for the editor.
    @State private var spoken: SpokenEntryModel?
    /// Says whether Speak opened the sheet, which then listens at once (voice 10.3).
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { heard }
            .noteScreen("Entry/\(configuration.mode)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if configuration.showsModeMenu {
                    ToolbarItem(placement: .principal) { modeMenu }
                }
                if let spoken, !isUnavailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        DictationControl(identifier: "EntryDictate", state: spoken.dictation.state, start: spoken.toggle, stop: spoken.toggle)
                    }
                }
            }
            .onAppear {
                if spoken == nil, !configuration.isEditing { spoken = services.spoken?() }
                listenIfAsked()
            }
            .onChange(of: router?.listens) { listenIfAsked() }
            .onDisappear { spoken?.dictation.cancel() }
            .onChange(of: spoken?.items?.map(\.id)) {
                // One record shows in the mode it belongs to (6.2).
                if let items = spoken?.items, items.count == 1, let mode = items.first.flatMap(mode) { setMode(mode) }
            }
    }

    /// The record or records understood, or the form of the mode.
    @ViewBuilder
    private var content: some View {
        if let spoken, let heard = spoken.heard, let items = spoken.items, items.contains(where: { $0.request != nil }) {
            if items.count == 1, let item = items.first, let dictated = EntryConfiguration(spoken: item, heard: heard) {
                form(dictated) { choice in Task { await spoken.choose(choice, for: item.id) } }
                    .id(item.id)
            } else {
                SpokenList(items: items, heard: heard, services: services, holdsWork: holdsWork) { choice, item in
                    Task { await spoken.choose(choice, for: item) }
                }
                .id(items.map(\.id))
            }
        } else {
            form(configuration)
        }
    }

    /// The sentence heard, which stays above the form (6.5), or why there is no dictation (6.1).
    @ViewBuilder
    private var heard: some View {
        if let spoken {
            if isUnavailable {
                DictationControl(state: spoken.dictation.state, start: {}, stop: {})
                    .fixedSize(horizontal: false, vertical: true)
            } else if let heard = spoken.heard {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(heard.isEmpty ? Self.listening : heard)
                            .foregroundStyle(heard.isEmpty ? Color.textSecondary : Color.textPrimary)
                            .accessibilityIdentifier("EntryHeard")
                        if spoken.items?.contains(where: { $0.request != nil }) == false {
                            Text(SpokenList.notUnderstood)
                                .font(.metadata)
                                .foregroundStyle(Color.textSecondary)
                                .accessibilityIdentifier("SpokenNotUnderstood")
                        }
                    }
                    Spacer()
                    if case .resolving = spoken.state {
                        ProgressView()
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.surfacePrimary)
            }
        }
    }

    static let listening = "Listening…"

    /// Starts the microphone as a tap on it would, where Speak asked for it. The editor has none and leaves the request.
    private func listenIfAsked() {
        guard let spoken, router?.takeListens() == true else { return }
        spoken.listen()
    }

    private var isUnavailable: Bool {
        if case .unavailable = spoken?.dictation.state { true } else { false }
    }

    private func mode(of item: SpokenEntryModel.Item) -> EntryMode? {
        EntryConfiguration(spoken: item, heard: "")?.mode
    }

    @ViewBuilder
    private func form(_ configuration: EntryConfiguration, choose: @escaping (VoiceResolver.Choice) -> Void = { _ in }) -> some View {
        switch configuration.mode {
        case .intake:
            IntakePage(configuration: configuration, services: services) { time in
                setTime(time)
                setMode(.carbohydrate)
            }
        case .carbohydrate:
            CarbohydrateEntryForm(configuration: configuration, services: services, holdsWork: holdsWork, choose: choose)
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
            // A mode chosen here is typed in: what was dictated goes.
            Picker("Mode", selection: Binding(get: { shown }, set: { spoken?.clear(); setMode($0) })) {
                ForEach(Self.modes, id: \.mode) { item in
                    Text(item.title).tag(item.mode)
                }
            }
        }
        .accessibilityIdentifier("EntryModeMenu")
    }
}
