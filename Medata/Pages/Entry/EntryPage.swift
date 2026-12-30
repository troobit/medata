import Navigation
import Records
import SwiftUI
import Tokens
import UIKit
import Voice

/// The entry sheet (records 2.1): the form of its mode, the menu that switches to another, and the
/// microphone, whose sentence opens the form of what was said (voice section 6). `RootTabs` presents it
/// for the router's entry surface; Records presents it to edit a record, when it shows that record's
/// form with no menu and no microphone (8.1).
struct EntryPage: View {
    private let configuration: EntryConfiguration
    private let services: EntryServices
    /// The mode menu's choice, and the mode of what was dictated; the presenter gives it to the router.
    private let setMode: (EntryMode) -> Void
    /// The time the preset list shows as `Enter amount` leaves it, nil where it shows none; the
    /// presenter gives it to the amount form (dosing 15.3).
    private let setTime: (Date?) -> Void
    /// Whether the form holds unsaved input; the presenter gives it to the router (platform 6.10).
    private let holdsWork: (Bool) -> Void
    @State private var spoken: SpokenEntryModel?
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var saysWhy = false

    init(
        configuration: EntryConfiguration, services: EntryServices, setMode: @escaping (EntryMode) -> Void = { _ in },
        setTime: @escaping (Date?) -> Void = { _ in }, holdsWork: @escaping (Bool) -> Void = { _ in }
    ) {
        self.configuration = configuration
        self.services = services
        self.setMode = setMode
        self.setTime = setTime
        self.holdsWork = holdsWork
        let resolver = configuration.isEditing ? nil : services.voice
        _spoken = State(initialValue: resolver.map {
            SpokenEntryModel(dictation: Dictation(transcriber: services.transcriber()), resolver: $0, left: services.afterSpokenLeft)
        })
    }

    var body: some View {
        content
            .noteScreen("Entry/\(shown.mode)")
            .safeAreaBar(edge: .top) {
                if let sentence {
                    Text(sentence)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, Spacing.s)
                        .accessibilityIdentifier("SpokenSentence")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if configuration.showsModeMenu {
                    ToolbarItem(placement: .principal) { modeMenu }
                }
                if let spoken {
                    ToolbarItem(placement: .primaryAction) { microphone(spoken) }
                }
            }
            .onChange(of: record?.id) {
                if let mode = record?.mode, mode != configuration.mode { setMode(mode) }
            }
            // The first use is what finds that there is no dictation. The alert is the page's, as one of a
            // toolbar item closes the sheet with it.
            .onChange(of: obstacle) { saysWhy = obstacle != nil }
            .alert(obstacle?.line ?? "", isPresented: $saysWhy) {
                if obstacle?.access == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Button(PermissionNotice.openSettingsLabel) { openURL(settings) }
                }
                Button("OK", role: .cancel) {}
            }
            // Speak opens the sheet listening, or listens on the one already open (voice 10.3).
            .onChange(of: router.listens, initial: true) {
                guard let spoken, router.takeListens() else { return }
                if obstacle == nil { spoken.listen() } else { saysWhy = true }
            }
            .onDisappear { spoken?.close() }
    }

    // MARK: The microphone

    /// Why there is no dictation.
    private var obstacle: DictationObstacle? {
        if case .unavailable(let obstacle) = spoken?.dictation.state { obstacle } else { nil }
    }

    /// Where there can be no dictation it stays, struck through, and says why at a tap: a notice on the
    /// sheet would stand over every record typed.
    @ViewBuilder
    private func microphone(_ spoken: SpokenEntryModel) -> some View {
        if obstacle != nil {
            Button("Dictate", systemImage: "microphone.slash") { saysWhy = true }
                .accessibilityIdentifier("DictateControl")
        } else {
            DictationControl(state: spoken.dictation.state, start: spoken.toggle, stop: spoken.toggle)
        }
    }

    // MARK: What was dictated

    private var items: [SpokenEntryModel.Item] { spoken?.items ?? [] }

    /// Whether the sentence is shown as a list: it holds a record, and something beside it.
    private var isList: Bool { items.count > 1 && items.contains { $0.mode != nil } }

    /// The one record of the sentence.
    private var record: SpokenEntryModel.Item? { items.count == 1 ? items.first : nil }

    /// What the form opens with: the dictated record, else what the presenter gave.
    private var shown: EntryConfiguration {
        guard let record, let mode = record.mode else { return configuration }
        return configuration.opened(on: record, mode)
    }

    /// The words heard, which stay at the top of the sheet (voice 6.5).
    private var sentence: String? {
        switch spoken?.state {
        case .listening(""): spoken?.dictation.state == .listening ? "Listening…" : nil
        case .listening(let heard), .resolving(let heard), .understood(let heard, _): "“\(heard)”"
        case .idle, nil: nil
        }
    }

    /// The model hears of each dictated record as it is stored, as the shell does.
    private var noting: EntryServices {
        var noting = services
        noting.afterSpokenSave = { [spoken] record, item in
            spoken?.didSave(item.id)
            services.afterSpokenSave(record, item)
        }
        return noting
    }

    // MARK: The form

    @ViewBuilder
    private var content: some View {
        if isList {
            SpokenList(items: items, configuration: configuration, services: noting, holdsWork: holdsWork) { choice, id in
                await spoken?.choose(choice, for: id)
            }
            .id(items.first?.id)
        } else {
            form(shown)
                .id(shown.spoken?.id)
        }
    }

    @ViewBuilder
    private func form(_ configuration: EntryConfiguration) -> some View {
        switch configuration.mode {
        case .intake:
            IntakePage(configuration: configuration, services: services) { time in
                setTime(time)
                setMode(.carbohydrate)
            }
        case .carbohydrate:
            CarbohydrateEntryForm(configuration: configuration, services: noting, holdsWork: holdsWork) { [spoken] choice in
                guard let id = configuration.spoken?.id else { return nil }
                return await spoken?.choose(choice, for: id)
            }
        case .insulin:
            InsulinEntryForm(configuration: configuration, services: noting, holdsWork: holdsWork)
        case .glucose:
            GlucoseEntryForm(configuration: configuration, services: noting, holdsWork: holdsWork)
        case .activity:
            ActivityEntryForm(configuration: configuration, services: noting, holdsWork: holdsWork)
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

    /// Any choice drops what was dictated. A list of several records is in none of the modes.
    private var modeMenu: some View {
        let current = isList ? nil : Self.menuItem(for: shown.mode)
        let count = items.count { $0.mode != nil }
        return Menu(Self.modes.first { $0.mode == current }?.title ?? (count == 1 ? "1 record" : "\(count) records")) {
            Picker("Mode", selection: Binding(get: { current }, set: { choose($0) })) {
                ForEach(Self.modes, id: \.mode) { item in
                    Text(item.title).tag(EntryMode?.some(item.mode))
                }
            }
        }
        .accessibilityIdentifier("EntryModeMenu")
    }

    private func choose(_ mode: EntryMode?) {
        guard let mode else { return }
        spoken?.clear()
        setMode(mode)
    }
}
