import AppIntents
import Dosing
import Foundation
import Glucose
import LibreLinkUp
import MedataKit
import Navigation
import Platform
import Records
import SwiftUI
import UserNotifications
import WidgetKit
import WidgetShared

@main
struct MedataApp: App {
    /// Names `SceneDelegate`, which opens the app-icon quick actions.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// The one router, shared by the views (environment), the launcher intents (dependency) and
    /// `SceneDelegate`. UIKit creates the scene delegate, and an intent's dependency resolves only
    /// while the system runs that intent, so the delegate reads it here.
    static let router = AppRouter()
    /// What an in-app open of the entry sheet carries (dosing design, Insulin sheet).
    static let prefill = EntryPrefill()
    /// Which page Settings shows, so Home's scheduled-dose card can show Insulin settings (dosing 11.8).
    static let settingsNavigation = SettingsNavigation()
    private let developerMode: DeveloperMode
    /// Nil when the database could not be opened. Nothing is then written, and the app shows only
    /// that it could not open its data (platform design, Error Handling).
    private let storage: Storage?
    /// The one event log, given to every writer of events and readings (records design, Data flow).
    /// Nil when `storage` is.
    private let eventLog: EventLog?
    private let artefacts: ArtefactStore
    /// Every deletion of records goes through this (records design, Deletion). Nil when `storage` is.
    private let deletion: RecordDeletion?
    /// Builds the export archive (records design, Export). Nil when `storage` is.
    private let export: ExportArchive?
    /// Current glucose, the glucose settings and the snapshot the widgets read (glucose design,
    /// Glucose service). Nil when `storage` is.
    private let glucose: GlucoseService?
    /// The three glucose sources and the `cgm` connection choice (glucose design, Sources). Nil
    /// when `storage` is, so no source is started without a database.
    private let sources: GlucoseSources?
    /// The one store of the insulin settings; its copies share their subscribers (dosing design, Insulin settings).
    private let insulinSettings = InsulinSettingsStore()
    /// The one read behind every suggested dose (dosing design, Loading and showing a suggested
    /// dose). Nil when `storage` is.
    private let doseLoader: DoseContextLoader?
    /// The scheduled doses and the one write for a new insulin dose (dosing design, Saving a new
    /// insulin dose). Nil when `storage` is.
    private let scheduledDoses: ScheduledDoseStore?
    /// Keeps the pending reminders as the scheduled doses need them (dosing design, Reminders).
    /// Nil when `storage` is.
    private let reminders: ReminderScheduler?
    /// The notification centre holds its delegate weakly. Nil when `storage` is: `Log` on a
    /// reminder then writes nothing and the reminders stand (dosing 12.5).
    private let reminderDelegate: ReminderDelegate?
    /// Home's scheduled-dose cards and low lines (dosing design, Scheduled doses and Lows). Nil when `storage` is.
    private let homeDosing: HomeDosing?
    /// The model behind Insulin settings. Nil when `storage` is.
    private let insulinSettingsModel: InsulinSettingsModel?
    /// The question a saved dose raised about a scheduled dose (dosing 11.10); held in memory only.
    private let question = ScheduleQuestionHolder()
    @Environment(\.scenePhase) private var scenePhase

    /// Everything is created here, not in a scene, so it exists for background launches.
    init() {
        let log = Log(category: "app")
        Self.resetDefaultsIfAsked()
        #if DEBUG
        DebugSources.storeSettingsIfAsked()
        DebugSeed.storeInsulinSettingsIfAsked()
        DebugSeed.storeSchedulesIfAsked()
        #endif
        let developerMode = DeveloperMode()
        log.launch(stubModels: Self.stubModels, developerMode: developerMode.isOn)

        let directory = Self.dataDirectory
        do {
            storage = try Storage(directory: directory, schema: Schema.all)
        } catch {
            let error = error as NSError
            log.error("storage_open_failed", .code("\(error.domain).\(error.code)"))
            storage = nil
        }
        eventLog = storage.map { EventLog(storage: $0) }
        #if DEBUG
        if let storage, let eventLog, let seed = ProcessInfo.processInfo.environment["MEDATA_SEED"] {
            DebugSeed.run(seed, storage: storage, log: eventLog, now: Self.now())
        }
        if let storage, ProcessInfo.processInfo.environment["MEDATA_REFUSE_DELETES"] != nil {
            DebugSeed.refuseDeletes(storage)
        }
        #endif
        let artefacts = ArtefactStore(directory: directory)
        self.artefacts = artefacts
        self.developerMode = developerMode
        if let storage, let eventLog {
            deletion = RecordDeletion(storage: storage, log: eventLog, artefacts: artefacts, developerMode: developerMode)
            // Files a deletion could not remove, or did not reach before the app stopped (records 10.9).
            let sweep = FileSweep(storage: storage, log: eventLog, artefacts: artefacts)
            Task.detached(priority: .utility) { await sweep.run() }
            let insulinSettings = insulinSettings
            // Made at launch, so the seeded doses are stored with the database (dosing 11.2).
            let stored = ScheduledDoseStore(storage: storage, log: eventLog, settings: insulinSettings, now: Self.now)
            var centre: any NotificationCentre = UNUserNotificationCenter.current()
            #if DEBUG
            centre = DebugNotifications() ?? centre
            #endif
            let reminders = ReminderScheduler(centre: centre, schedules: stored)
            // Every change to a schedule and every dose saved or logged refreshes the reminders.
            let scheduledDoses = stored.notifying { Task { await reminders.refresh() } }
            self.scheduledDoses = scheduledDoses
            self.reminders = reminders
            reminderDelegate = Self.startReminders(reminders, settings: insulinSettings)
            let homeDosing = HomeDosing(schedules: scheduledDoses)
            self.homeDosing = homeDosing
            insulinSettingsModel = InsulinSettingsModel(settings: insulinSettings, schedules: scheduledDoses, reminders: reminders)
            #if DEBUG
            DebugSeed.adjustIfAsked(scheduledDoses, storage: storage, prefill: Self.prefill, now: Self.now())
            #endif
            let export = ExportArchive(storage: storage, artefacts: artefacts, settings: {
                Presets().exportSettings() + GlucoseSettings(defaults: .standard).exportSettings()
                    + insulinSettings.exportSettings() + scheduledDoses.exportSettings()
            })
            // An archive an interrupted export left (records 12.7). Done here, before a new one can be asked for.
            export.sweep()
            self.export = export
            // Made here, so the snapshot is published when a reading is stored with no scene (glucose 11.2).
            var container = SharedContainer.glucose ?? directory.appending(path: "glucose", directoryHint: .isDirectory)
            #if DEBUG
            // A launch given its own data directory keeps its snapshot and request gate there too,
            // so one UI test's requests do not close the gate for the next.
            if ProcessInfo.processInfo.environment["MEDATA_DIRECTORY"] != nil {
                container = directory.appending(path: "glucose", directoryHint: .isDirectory)
            }
            #endif
            let glucose = GlucoseService(
                storage: storage, eventLog: eventLog, defaults: .standard, container: container,
                reloadWidgets: { WidgetCenter.shared.reloadAllTimelines() }
            )
            self.glucose = glucose
            // Home's lows are the readings below glucose's lower bound, now and after every change of it.
            homeDosing.follow(glucose)
            doseLoader = DoseContextLoader(sources: DoseSources(glucose: glucose), log: eventLog, settings: insulinSettings)
            sources = Self.startSources(storage: storage, eventLog: eventLog, glucose: glucose, container: container)
        } else {
            deletion = nil
            scheduledDoses = nil
            reminders = nil
            reminderDelegate = nil
            homeDosing = nil
            insulinSettingsModel = nil
            export = nil
            glucose = nil
            doseLoader = nil
            sources = nil
        }

        // Registered whether or not the database opened; with no sources the task does nothing (glucose 5.3).
        let sources = sources
        GlucoseRefresh.register { await sources?.refreshInBackground() }

        let router = Self.router
        AppDependencyManager.shared.add(dependency: router)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let storage, let eventLog, let deletion, let export, let glucose, let sources, let doseLoader, let scheduledDoses, let reminders,
                   let homeDosing, let insulinSettingsModel {
                    RootTabs(
                        entry: entryServices(storage: storage, log: eventLog, loader: doseLoader, schedules: scheduledDoses),
                        deletion: deletion, export: export, question: question,
                        confirm: { try? scheduledDoses.confirm($0) }
                    )
                        .environment(Self.router)
                        .environment(Self.prefill)
                        .environment(Self.settingsNavigation)
                        .environment(homeDosing)
                        .environment(insulinSettingsModel)
                        .environment(developerMode)
                        .environment(glucose)
                        .environment(sources)
                        .onChange(of: scenePhase) { _, phase in
                            // Every app open reads what each source's schedule allows (glucose design, Schedules).
                            guard phase == .active else { return }
                            Task { await sources.sceneBecameActive() }
                            Task { await reminders.refresh() }
                        }
                        .onOpenURL { url in
                            // A link only opens its destination; it writes nothing (6.9). Unknown links are dropped.
                            if let destination = Destination(url: url) {
                                Self.router.open(destination)
                            }
                        }
                } else {
                    Text("Medata's data could not be opened.")
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    /// What the entry sheet writes through, with dosing's part of it: the product names, the
    /// suggested dose, what a new insulin dose opens with and is saved by, and the insulin sheet
    /// opening by itself after a new intake (dosing 8.6).
    private func entryServices(
        storage: Storage, log: EventLog, loader: DoseContextLoader, schedules: ScheduledDoseStore
    ) -> EntryServices {
        let now = Self.now, settings = insulinSettings, question = question
        let saver = InsulinDoseSaver(schedules: schedules)
        var services = EntryServices(database: storage.database, log: log, presets: Presets(), now: now)
        services.product = { settings.read().product(for: $0).raw }
        services.suggestedDose = { SuggestedDoseModel(storage: storage, loader: loader, reference: $0, now: now) }
        services.insulinSheet = { prefill in
            let instant = LocalInstant(now(), in: .current), stored = schedules.all()
            return try await storage.database.read {
                try loadInsulinSheetContext($0, loader: loader, prefill: prefill, schedules: stored, now: instant)
            }
        }
        services.saveInsulin = { dose, opening, adjust in
            if case .ask(let asked) = try await saver.save(dose, opening: opening, adjust: adjust) {
                question.asked = asked
            }
        }
        services.afterCarbohydrateSave = { event in
            Task {
                let instant = LocalInstant(now(), in: .current)
                let offers = try? await storage.database.read {
                    try shouldOfferBolus($0, loader: loader, subject: event.id, now: instant)
                }
                // The form has already said it holds no work, so the router opens the insulin
                // mode as the surface closes.
                if offers == true { Self.router.open(.entry(.insulin)) }
            }
        }
        return services
    }

    /// Registers the reminders' category and sets the notification delegate, here and not in a
    /// scene so both exist when the system launches the app in the background for `Log` (dosing
    /// 12.4). Refreshes the reminders at this launch and after each change of the insulin
    /// settings, which hold the interval and the repeat count.
    private static func startReminders(_ reminders: ReminderScheduler, settings: InsulinSettingsStore) -> ReminderDelegate {
        let centre = UNUserNotificationCenter.current()
        centre.setNotificationCategories([ReminderScheduler.category])
        let delegate = ReminderDelegate(actions: ReminderDelegate.actions(scheduler: reminders, router: router, prefill: prefill))
        centre.delegate = delegate
        let changes = settings.changes()
        Task {
            await reminders.refresh()
            for await _ in changes {
                await reminders.refresh()
            }
        }
        return delegate
    }

    /// The present moment. A Debug build given `MEDATA_NOW`, in seconds since 1970, stays at that
    /// instant, so a UI test's times of day and scheduled doses do not depend on when it runs.
    static let now: @Sendable () -> Date = {
        #if DEBUG
        if let seconds = ProcessInfo.processInfo.environment["MEDATA_NOW"].flatMap(Double.init) {
            let fixed = Date(timeIntervalSince1970: seconds)
            return { fixed }
        }
        #endif
        return { .now }
    }()

    /// Makes the three sources and starts those that are set up. Done at launch, not in a scene,
    /// so each works when the system launches the app in the background (glucose 4.2, 5.3, 6.4).
    private static func startSources(storage: Storage, eventLog: EventLog, glucose: GlucoseService, container: URL) -> GlucoseSources {
        let ingestor = GlucoseIngestor(storage: storage, eventLog: eventLog)
        var health: any HealthStore = HealthKitStore()
        var client = LibreLinkUpClient()
        var credentials: any CredentialStore = Credentials()
        var decoder: any SensorDecoder = PendingSensorDecoder()
        let bluetooth = BluetoothSensorLink()
        var link: any SensorLink = bluetooth
        var real = true
        #if DEBUG
        if let fakes = DebugSources() {
            (health, client, credentials, decoder, link, real) = (fakes.health, fakes.client, fakes.credentials, fakes.decoder, fakes.link, false)
        }
        #endif
        let libreLinkUp = LibreLinkUpSource(
            ingestor: ingestor, client: client, container: container, credentials: credentials, scheduler: GlucoseRefresh(), defaults: .standard
        )
        // A launch the system makes for the sensor has to find the central before launch finishes.
        // Otherwise the central waits for the first search or connection, which is when the
        // system asks for Bluetooth access.
        if real, glucose.settings.cgmConnection == .sensor, SensorSource.isPaired(in: .standard) {
            bluetooth.createCentral()
        }
        let sources = GlucoseSources(
            appleHealth: AppleHealthSource(ingestor: ingestor, health: health, defaults: .standard),
            libreLinkUp: libreLinkUp,
            sensor: SensorSource(ingestor: ingestor, link: link, decoder: decoder, credentials: credentials, defaults: .standard),
            ingestor: ingestor, service: glucose, defaults: .standard
        )
        sources.launch()
        // Samples added while the phone was locked are read once it is unlocked (glucose 4.3).
        let appleHealth = sources.appleHealth
        Task {
            for await _ in NotificationCenter.default.notifications(named: UIApplication.protectedDataDidBecomeAvailableNotification).map({ _ in }) {
                await appleHealth.protectedDataBecameAvailable()
            }
        }
        return sources
    }

    /// `Application Support/Medata/`. A Debug build takes another from `MEDATA_DIRECTORY`, so the
    /// UI tests can give it one that cannot be opened.
    private static var dataDirectory: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MEDATA_DIRECTORY"] {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        #endif
        return .medataDirectory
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
