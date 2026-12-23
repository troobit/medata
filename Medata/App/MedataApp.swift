import AppIntents
import Dosing
import Estimation
import Foundation
import Glucose
import Launchers
import LibreLinkUp
import MedataKit
import Navigation
import Platform
import Records
import SwiftUI
import Training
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
    /// Reads what every suggested dose is worked out from (dosing design, Loading and showing a
    /// suggested dose). Nil when `storage` is.
    private let dose: DoseContextLoader?
    /// The scheduled doses and their logging (dosing design, Scheduled doses). Nil when `storage` is.
    private let schedules: ScheduledDoseStore?
    /// What Home shows for dosing (dosing design, Home). Nil when `storage` is.
    private let homeDosing: HomeDosing?
    /// What Insulin settings shows and changes (dosing design, Insulin settings). Nil when `storage` is.
    private let insulinSettings: InsulinSettingsModel?
    /// Keeps the notifications the system holds in step with them (dosing design, Reminders). Nil when `storage` is.
    private let reminders: ReminderScheduler?
    /// Kept here because the notification centre does not keep it.
    private let reminderDelegate: ReminderDelegate
    /// What an in-app open of the entry sheet carries, for the pages that open it and the one that takes it.
    private let prefill = EntryPrefill()
    /// The three glucose sources and the `cgm` connection choice (glucose design, Sources). Nil
    /// when `storage` is, so no source is started without a database.
    private let sources: GlucoseSources?
    /// The capture page's state, and the estimator over the build's models, food database and
    /// estimate order, each decoded here once (estimation design, Capture surface).
    private let capture: CaptureModel
    /// What the meal review and meal detail work through. Nil when `storage` is, and when the food database did not load.
    private let meals: MealServices?
    /// What training's pages work through, whose stores are what `DeveloperMode` counts and deletes. Nil when `storage` is.
    private let training: TrainingServices?
    @Environment(\.scenePhase) private var scenePhase

    /// Everything is created here, not in a scene, so it exists for background launches.
    init() {
        let log = Log(category: "app")
        Self.resetDefaultsIfAsked()
        #if DEBUG
        DebugSources.storeSettingsIfAsked()
        #endif
        let developerMode = DeveloperMode()
        log.launch(stubModels: Self.stubModels, developerMode: developerMode.isOn)
        var captureServices = AppModels.capture(developerMode: developerMode)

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
        if let storage, let tables = ProcessInfo.processInfo.environment["MEDATA_REFUSE_INSERTS"] {
            DebugSeed.refuseInserts(storage, into: tables.split(separator: ",").map(String.init))
        }
        #endif
        let artefacts = ArtefactStore(directory: directory)
        self.artefacts = artefacts
        self.developerMode = developerMode
        if let storage, let eventLog {
            let training = TrainingServices(storage: storage, developerMode: developerMode)
            self.training = training
            let outbox = training.outbox
            let deletion = RecordDeletion(
                storage: storage, log: eventLog, artefacts: artefacts, developerMode: developerMode, dropOutboxSnapshot: { await outbox.withdraw() }
            )
            self.deletion = deletion
            // Files a deletion could not remove, or did not reach before the app stopped (records 10.9).
            let sweep = FileSweep(storage: storage, log: eventLog, artefacts: artefacts)
            Task.detached(priority: .utility) { await sweep.run() }
            // It reads through a store of its own, since the app's announces its changes to it.
            let reminders = ReminderScheduler(
                schedules: ScheduledDoseStore(storage: storage, log: eventLog, now: Self.now), centre: Self.notificationCentre
            )
            self.reminders = reminders
            let schedules = ScheduledDoseStore(storage: storage, log: eventLog, now: Self.now, afterChange: { Task { await reminders.refresh() } })
            self.schedules = schedules
            insulinSettings = InsulinSettingsModel(schedules: schedules, reminders: reminders)
            let export = ExportArchive(storage: storage, artefacts: artefacts, settings: {
                Presets().exportSettings() + GlucoseSettings(defaults: .standard).exportSettings() + InsulinSettingsStore().exportSettings()
                    + schedules.exportSettings()
            })
            // An archive an interrupted export left (records 12.7). Done here, before a new one can be asked for.
            export.sweep()
            self.export = export
            training.stores.forEach(developerMode.register)
            // What a write cut short left, and what was collected of deleted meals (training 11.4, records 10.9). Here, before one can be written.
            training.bundles.cleanUp()
            training.notes.cleanUp()
            // What a pull has finished with goes, then what the next may copy is published (training 15.1, 15.9).
            let inbox = training.inbox
            Task.detached(priority: .utility) {
                await inbox.process()
                await outbox.publish()
            }
            // Told of each attempt once its result is on screen (training 11.5).
            captureServices.observers = AttemptObservers([
                AttemptRecorder(storage: storage, bundles: training.bundles, developerMode: developerMode, inBackground: BackgroundWork.run),
            ])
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
            let dose = DoseContextLoader(log: eventLog, sources: DoseSources(glucose: glucose))
            self.dose = dose
            meals = AppModels.foodDatabase.map {
                MealServices(storage: storage, log: eventLog, artefacts: artefacts, foods: $0, deletion: deletion, dose: dose, now: Self.now)
            }
            homeDosing = HomeDosing(schedules: schedules, glucose: glucose)
            sources = Self.startSources(storage: storage, eventLog: eventLog, glucose: glucose, container: container)
        } else {
            deletion = nil
            export = nil
            glucose = nil
            dose = nil
            meals = nil
            training = nil
            homeDosing = nil
            insulinSettings = nil
            schedules = nil
            reminders = nil
            sources = nil
        }
        capture = CaptureModel(services: captureServices)

        // Registered whether or not the database opened; with no sources the task does nothing (glucose 5.3).
        let sources = sources
        GlucoseRefresh.register { await sources?.refreshInBackground() }

        let router = Self.router
        AppDependencyManager.shared.add(dependency: router)
        // Registered whether or not the database opened: before the first unlock after a restart it
        // does not, and `Log` then writes nothing and leaves the reminders to come (dosing 12.5).
        reminderDelegate = ReminderDelegate(actions: ReminderActions(schedules: schedules, reminders: reminders, prefill: prefill, router: router))
        reminderDelegate.register()
        // At every launch, one in the background included (dosing 12.6).
        if let reminders { Task { await reminders.run() } }
        #if DEBUG
        if let schedules { DebugSources.adjustIfAsked(schedules, now: Self.now(), prefill: prefill, router: router) }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let storage, let eventLog, let deletion, let export, let glucose, let dose, let homeDosing, let insulinSettings, let schedules, let reminders,
                    let sources, let training {
                    RootTabs(
                        entry: EntryServices(
                            database: storage.database, log: eventLog, presets: Presets(), dose: dose, schedules: schedules, now: Self.now,
                            product: { InsulinSettingsStore().read().product(for: $0) }
                        ),
                        deletion: deletion, export: export, capture: capture
                    )
                        .modifier(NoteAffordance())
                        .environment(Self.router)
                        .environment(prefill)
                        .environment(developerMode)
                        .environment(glucose)
                        .environment(homeDosing)
                        .environment(insulinSettings)
                        .environment(sources)
                        .environment(meals)
                        .environment(training)
                        .onChange(of: scenePhase) { _, phase in
                            // As the app is left, with the system's time for it asked for at once (training 15.1).
                            if phase == .background { Task.immediate { await BackgroundWork.run { await training.outbox.publish() } } }
                            // Every app open reads what each source's schedule allows (glucose design,
                            // Schedules), and plans the reminders of the days ahead (dosing 12.6).
                            guard phase == .active else { return }
                            Task { await sources.sceneBecameActive() }
                            Task { await reminders.refresh() }
                            Task { await training.inbox.process() }
                        }
                        .onChange(of: developerMode.isOn) { Task { await training.outbox.publish() } }
                        .onOpenURL { url in
                            // A link only opens its destination; it writes nothing (6.9). Unknown links are dropped.
                            if let destination = Destination(url: url) {
                                Self.router.open(destination)
                            }
                        }
                        // A launcher opens its destination here, before the app comes to the foreground (platform 7.2).
                        .onAppIntentExecution(CaptureIntent.self) { _ in Self.router.open(CaptureIntent.launcher.destination) }
                        .onAppIntentExecution(LogDoseIntent.self) { _ in Self.router.open(LogDoseIntent.launcher.destination) }
                } else {
                    Text("Medata's data could not be opened.")
                }
            }
            .preferredColorScheme(.dark)
        }
    }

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

    /// The present moment for what is recorded and dosed. A Debug build can be given another to start from.
    private static let now: @Sendable () -> Date = {
        #if DEBUG
        if let now = DebugSources.clockIfAsked() { return now }
        #endif
        return { .now }
    }()

    /// The system's notification centre. A Debug build can be given one that asks for nothing of the user.
    private static var notificationCentre: any NotificationCentre {
        #if DEBUG
        if let centre = DebugSources.notificationsIfAsked() { return centre }
        #endif
        return UNUserNotificationCenter.current()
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
