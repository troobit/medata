import Dosing
import Estimation
import FoodLookup
import Foundation
import Glucose
import LibreLinkUp
import MedataKit
import Platform
import Records
import Training
import UIKit
import UserNotifications
import Voice
import WidgetKit
import WidgetShared

/// The app's data, once its database is open. The system may start the app in the background before
/// the first unlock after a restart, when the file cannot be read, so a failure is not kept:
/// whatever needs the data calls `open`, which tries again (platform design, Background launches).
@Observable final class DataAccess {
    /// Nil until the database is open. Nothing is then written, and the app shows only that it
    /// could not open its data (platform design, Error Handling).
    private(set) var data: AppData?
    @ObservationIgnored private let developerMode: DeveloperMode

    init(developerMode: DeveloperMode) {
        self.developerMode = developerMode
    }

    /// The data, opened now where it is not open yet.
    @discardableResult func open() -> AppData? {
        if data == nil {
            do {
                data = try AppData(developerMode: developerMode)
            } catch {
                let error = error as NSError
                Log(category: "app").error("storage_open_failed", .code("\(error.domain).\(error.code)"))
            }
        }
        return data
    }
}

/// What the app works through over its one database. Made once in a process.
struct AppData {
    let storage: Storage
    /// The one event log, given to every writer of events and readings (records design, Data flow).
    let eventLog: EventLog
    /// Every deletion of records goes through this (records design, Deletion).
    let deletion: RecordDeletion
    /// Builds the export archive (records design, Export).
    let export: ExportArchive
    /// Current glucose, the glucose settings and the snapshot the widgets read (glucose design, Glucose service).
    let glucose: GlucoseService
    /// Reads what every suggested dose is worked out from (dosing design, Loading and showing a suggested dose).
    let dose: DoseContextLoader
    /// The scheduled doses and their logging (dosing design, Scheduled doses).
    let schedules: ScheduledDoseStore
    /// What Home shows for dosing (dosing design, Home).
    let homeDosing: HomeDosing
    /// What Insulin settings shows and changes (dosing design, Insulin settings).
    let insulinSettings: InsulinSettingsModel
    /// Keeps the notifications the system holds in step with the scheduled doses (dosing design, Reminders).
    let reminders: ReminderScheduler
    /// The three glucose sources and the `cgm` connection choice (glucose design, Sources).
    let sources: GlucoseSources
    /// What the meal review and meal detail work through. Nil when the food database did not load.
    let meals: MealServices?
    /// The one food lookup, given to whatever asks for a food's carbohydrate (lookup 1.2). Nil when the food database did not load.
    let lookup: (any FoodLookingUp)?
    /// What training's pages work through, whose stores are what `DeveloperMode` counts and deletes.
    let training: TrainingServices
    /// The capture page's state, and the estimator over the build's models, food database and
    /// estimate order, each decoded here once (estimation design, Capture surface).
    let capture: CaptureModel
    /// The voice switch, the list of what voice wrote last, and the resolver of a spoken request, which has
    /// no lookup (voice design, Writing through Siri). Siri's tools and the entry sheet's microphone share it.
    let voice: VoiceData

    /// Throws where the database cannot be opened, having made nothing over it.
    init(developerMode: DeveloperMode) throws {
        let directory = Self.directory
        let storage = try Storage(directory: directory, schema: Schema.all)
        self.storage = storage
        let eventLog = EventLog(storage: storage)
        self.eventLog = eventLog
        #if DEBUG
        if let seed = ProcessInfo.processInfo.environment["MEDATA_SEED"] {
            DebugSeed.run(seed, storage: storage, log: eventLog, now: Self.now())
        }
        if ProcessInfo.processInfo.environment["MEDATA_REFUSE_DELETES"] != nil {
            DebugSeed.refuseDeletes(storage)
        }
        if let tables = ProcessInfo.processInfo.environment["MEDATA_REFUSE_INSERTS"] {
            DebugSeed.refuseInserts(storage, into: tables.split(separator: ",").map(String.init))
        }
        #endif
        let artefacts = ArtefactStore(directory: directory)
        let training = TrainingServices(storage: storage, developerMode: developerMode)
        self.training = training
        let (outbox, spoken) = (training.outbox, training.spoken)
        let deletion = RecordDeletion(
            storage: storage, log: eventLog, artefacts: artefacts, developerMode: developerMode,
            dropOutboxSnapshot: {
                // The request kept of a deleted record goes with it (voice 7.2).
                spoken.cleanUp()
                await outbox.withdraw()
            }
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
                + schedules.exportSettings() + LookupSettings.Store().exportSettings() + VoiceSettings.Store().exportSettings()
        })
        // An archive an interrupted export left (records 12.7). Done here, before a new one can be asked for.
        export.sweep()
        self.export = export
        training.stores.forEach(developerMode.register)
        // What a write cut short left, and what was collected of deleted meals (training 11.4, records 10.9). Here, before one can be written.
        training.bundles.cleanUp()
        training.notes.cleanUp()
        training.spoken.cleanUp()
        // The inputs of attempts the app's end left without a bundle. Listed here, before a capture can add one (training 11.10, 11.12).
        let keptInputs = KeptInputs(storage: storage).attempts()
        let recorder = AttemptRecorder(
            storage: storage, bundles: training.bundles, developerMode: developerMode, inBackground: BackgroundWork.run,
            publish: { await outbox.publish() }
        )
        // What a pull has finished with goes, then what the next may copy is published (training 15.1, 15.9).
        let inbox = training.inbox
        Task.detached(priority: .utility) {
            await inbox.process()
            await recorder.recover(keptInputs)
            await outbox.publish()
        }
        var captureServices = AppModels.capture(developerMode: developerMode)
        captureServices.observers = AttemptObservers([recorder])
        capture = CaptureModel(services: captureServices)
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
        lookup = meals.map {
            FoodLookupService(
                presets: $0.presets, index: $0.foodIndex, eventLog: eventLog, reader: storage.database, settings: LookupSettings.Store(),
                online: AppModels.onlineFoodSources, places: AppModels.places, now: Self.now
            )
        }
        homeDosing = HomeDosing(schedules: schedules, glucose: glucose)
        sources = Self.startSources(storage: storage, eventLog: eventLog, glucose: glucose, container: container)
        let voiceSettings = VoiceSettings.Store()
        voice = VoiceData(
            settings: voiceSettings, journal: VoiceJournal(),
            resolver: VoiceResolver(lookup: Self.lookup, presets: Presets(), settings: voiceSettings, now: Self.now)
        )
        // At every launch, one in the background included (dosing 12.6).
        Task { await reminders.run() }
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
        return sources
    }

    /// The food lookup voice asks. The app has none; a Debug build can be given one with fixed answers.
    private static var lookup: (any FoodLookingUp)? {
        #if DEBUG
        if let lookup = DebugVoice.lookupIfAsked() { return lookup }
        #endif
        return nil
    }

    /// The present moment for what is recorded and dosed. A Debug build can be given another to start from.
    static let now: @Sendable () -> Date = {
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
    private static var directory: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MEDATA_DIRECTORY"] {
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        #endif
        return .medataDirectory
    }
}
