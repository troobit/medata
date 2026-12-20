import AppIntents
import Foundation
import Glucose
import MedataKit
import Navigation
import Platform
import Records
import SwiftUI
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
    /// Current glucose, and the snapshot the widgets read (glucose design, Glucose service). Nil
    /// when `storage` is.
    private let glucose: GlucoseService?
    /// The three glucose sources and the `cgm` connection (glucose design, Sources). Nil when
    /// `storage` is, so no source is started.
    private let glucoseSources: GlucoseSources?
    @Environment(\.scenePhase) private var scenePhase

    /// Everything is created here, not in a scene, so it exists for background launches.
    init() {
        let log = Log(category: "app")
        Self.resetDefaultsIfAsked()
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
            DebugSeed.run(seed, storage: storage, log: eventLog)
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
            let export = ExportArchive(storage: storage, artefacts: artefacts, settings: {
                Presets().exportSettings() + GlucoseSettings.load(from: .standard).exportSettings()
            })
            // An archive an interrupted export left (records 12.7). Done here, before a new one can be asked for.
            export.sweep()
            self.export = export
            let container = Self.glucoseContainer(directory, log: log)
            // Here, not in a scene, so the snapshot is published and the sources read on a
            // background launch (glucose 11.2, design Schedules).
            let glucose = GlucoseService(
                storage: storage, eventLog: eventLog, defaults: .standard, container: container,
                reloadWidgets: { WidgetCenter.shared.reloadAllTimelines() }
            )
            self.glucose = glucose
            glucoseSources = Self.makeGlucoseSources(storage: storage, eventLog: eventLog, container: container, service: glucose)
        } else {
            deletion = nil
            export = nil
            glucose = nil
            glucoseSources = nil
        }

        let router = Self.router
        AppDependencyManager.shared.add(dependency: router)
        Self.registerBackgroundRefresh(glucoseSources)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let storage, let eventLog, let deletion, let export, let glucose, let glucoseSources {
                    RootTabs(
                        entry: EntryServices(database: storage.database, log: eventLog, presets: Presets()), deletion: deletion,
                        export: export, glucose: glucose, glucoseSources: glucoseSources
                    )
                        .environment(Self.router)
                        .environment(developerMode)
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
        .onChange(of: scenePhase) {
            // Every app open (glucose design, Schedules).
            if scenePhase == .active, let glucoseSources {
                Task { await glucoseSources.sceneBecameActive() }
            }
        }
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

    /// The sources over the app's one event log, started at once. The sensor's central is created
    /// here when a sensor is paired and selected, so a launch the system makes for the sensor finds
    /// its delegate (glucose 6.4).
    private static func makeGlucoseSources(storage: Storage, eventLog: EventLog, container: URL, service: GlucoseService) -> GlucoseSources {
        let ingestor = GlucoseIngestor(storage: storage, eventLog: eventLog)
        #if DEBUG
        if DebugSources.isOn {
            return DebugSources.make(ingestor: ingestor, container: container, service: service)
        }
        #endif
        let sensorLink = CentralSensorLink()
        if service.settings.cgmConnection == .sensor, SensorSource.isPaired(in: .standard) {
            sensorLink.createCentral()
        }
        return GlucoseSources(
            appleHealth: AppleHealthSource(store: HealthKitStore(), ingestor: ingestor),
            libreLinkUp: LibreLinkUpSource(directory: container, ingestor: ingestor, scheduler: BackgroundRefreshScheduler()),
            sensor: SensorSource(link: sensorLink, decoder: UnreadableSensorDecoder(), ingestor: ingestor),
            ingestor: ingestor, service: service
        )
    }

    /// Registers the background refresh task on every launch, before launch ends, so a launch for
    /// the task finds it (glucose 5.3). The task fetches only while LibreLinkUp is the `cgm`
    /// connection. With no database, nothing runs.
    private static func registerBackgroundRefresh(_ glucoseSources: GlucoseSources?) {
        BackgroundRefreshScheduler.register {
            await glucoseSources?.refreshInBackground()
        }
    }

    /// `glucose/` in the App Group container, which the widgets read. A build without the App Group
    /// writes the snapshot beside the database, where no widget can read it, and logs that. Over
    /// fake sources the files are kept beside the database too, so no widget sees them.
    private static func glucoseContainer(_ directory: URL, log: Log) -> URL {
        #if DEBUG
        if DebugSources.isOn {
            return directory.appending(path: "glucose", directoryHint: .isDirectory)
        }
        #endif
        if let container = SharedContainer.glucose {
            return container
        }
        log.error("app_group_unavailable")
        return directory.appending(path: "glucose", directoryHint: .isDirectory)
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
