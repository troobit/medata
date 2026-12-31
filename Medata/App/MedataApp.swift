import AppIntents
import Dosing
import Foundation
import Launchers
import Navigation
import Platform
import Records
import SwiftUI
import Voice

@main
struct MedataApp: App {
    /// Names `SceneDelegate`, which opens the app-icon quick actions.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// The one router, shared by the views (environment), the launcher intents (dependency) and
    /// `SceneDelegate`. UIKit creates the scene delegate, and an intent's dependency resolves only
    /// while the system runs that intent, so the delegate reads it here.
    static let router = AppRouter()
    private let developerMode: DeveloperMode
    /// The database and what works over it.
    private let access: DataAccess
    /// Kept here because the notification centre does not keep it.
    private let reminderDelegate: ReminderDelegate
    /// What an in-app open of the entry sheet carries, for the pages that open it and the one that takes it.
    private let prefill = EntryPrefill()
    /// What a spoken record is written, noted and undone through.
    private let voice: VoiceServices
    @Environment(\.scenePhase) private var scenePhase

    /// Everything is created here, not in a scene, so it exists for background launches.
    init() {
        let log = Log(category: "app")
        Self.resetDefaultsIfAsked()
        #if DEBUG
        DebugSources.storeSettingsIfAsked()
        DebugVoice.keepDictationIfAsked()
        #endif
        let developerMode = DeveloperMode()
        log.launch(
            stubModels: Self.stubModels, developerMode: developerMode.isOn,
            models: AppModels.provider?.identities.map { ($0.role.rawValue, $0.identity.version) } ?? []
        )
        self.developerMode = developerMode

        let access = DataAccess(developerMode: developerMode)
        self.access = access
        let data = access.open()

        // Registered whether or not the database opened; where it still does not, the task does nothing (glucose 5.3).
        GlucoseRefresh.register { await access.open()?.sources.refreshInBackground() }

        let router = Self.router
        AppDependencyManager.shared.add(dependency: router)
        // What the recording tools work through. It opens the database itself, as a tool can run in a launch with no scene.
        let voice = VoiceServices(router: router, prefill: prefill) {
            access.open().map { VoiceServices.Source(entry: Self.entry(over: $0), deletion: $0.deletion, voice: $0.voice, kept: $0.training.spoken) }
        }
        AppDependencyManager.shared.add(dependency: voice)
        self.voice = voice
        // Registered whether or not the database opened. Where it still does not when the user answers a
        // reminder, `Log` writes nothing and leaves the reminders to come (dosing 12.5).
        reminderDelegate = ReminderDelegate { [prefill] in
            let data = access.open()
            return ReminderActions(schedules: data?.schedules, reminders: data?.reminders, prefill: prefill, router: router)
        }
        reminderDelegate.register()
        // At an unlock, the first after a restart included: the database can then be opened, and
        // samples added while the phone was locked are read (glucose 4.3).
        Task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification).map({ _ in }) {
                await access.open()?.sources.appleHealth.protectedDataBecameAvailable()
            }
        }
        #if DEBUG
        DebugVoice.adjustIfAsked(through: voice)
        if let data {
            DebugSources.adjustIfAsked(data.schedules, now: AppData.now(), prefill: prefill, router: router)
            DebugCapture()?.shootIfAsked(data.capture, data.training.entries, router)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let data = access.data {
                    RootTabs(
                        entry: Self.entry(over: data),
                        deletion: data.deletion, export: data.export, capture: data.capture
                    )
                        .modifier(NoteAffordance())
                        .environment(Self.router)
                        .environment(prefill)
                        .environment(voice)
                        .environment(developerMode)
                        .environment(data.glucose)
                        .environment(data.homeDosing)
                        .environment(data.insulinSettings)
                        .environment(data.sources)
                        .environment(data.meals)
                        .environment(data.training)
                        .onChange(of: developerMode.isOn) { Task { await data.training.outbox.publish() } }
                } else {
                    Text("Medata's data could not be opened.")
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // As the app is left, with the system's time for it asked for at once (training 15.1).
                if phase == .background, let outbox = access.data?.training.outbox {
                    Task.immediate { await BackgroundWork.run { await outbox.publish() } }
                }
                // The phone is unlocked by now, whatever it was when the app was started.
                guard phase == .active, let data = access.open() else { return }
                // Every app open reads what each source's schedule allows (glucose design,
                // Schedules), and plans the reminders of the days ahead (dosing 12.6).
                Task { await data.sources.sceneBecameActive() }
                Task { await data.reminders.refresh() }
                Task { await data.training.inbox.process() }
            }
            .onOpenURL { url in
                // A link only opens its destination; it writes nothing (6.9). Unknown links are dropped.
                if let destination = Destination(url: url) {
                    Self.router.open(destination)
                }
            }
            // A launcher opens its destination here, before the app comes to the foreground (platform 7.2).
            .onAppIntentExecution(CaptureIntent.self) { _ in Self.router.open(CaptureIntent.launcher.destination) }
            .onAppIntentExecution(LogDoseIntent.self) { _ in Self.router.open(LogDoseIntent.launcher.destination) }
            .onAppIntentExecution(SpeakIntent.self) { _ in Self.router.open(SpeakIntent.launcher.destination) }
            .preferredColorScheme(.dark)
        }
    }

    /// What the entry sheet and voice both write through.
    private static func entry(over data: AppData) -> EntryServices {
        let resolver = data.voice.resolver
        return EntryServices(
            database: data.storage.database, log: data.eventLog, presets: Presets(), dose: data.dose, schedules: data.schedules, now: AppData.now,
            product: { InsulinSettingsStore().read().product(for: $0) },
            spoken: { SpokenEntryModel(dictation: Dictation(transcriber: transcriber), parser: SentenceParser(), resolver: resolver) }
        )
    }

    /// The system's transcription. A Debug build can be given one that hears a fixed text.
    private static var transcriber: any Transcriber {
        #if DEBUG
        if let fixed = DebugVoice.transcriber { return fixed }
        #endif
        return SpeechTranscription()
    }

    /// A Debug build given `MEDATA_RESET_DEFAULTS` starts with no stored settings, as on a first
    /// launch, so the UI tests can check what a setting starts as.
    private static func resetDefaultsIfAsked() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MEDATA_RESET_DEFAULTS"] != nil, let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        #endif
    }

    /// Whether this build replaces the bundled models with stubs (`make debug-stub`).
    private static var stubModels: Bool {
        #if MODEL_STUB
        true
        #else
        false
        #endif
    }
}
