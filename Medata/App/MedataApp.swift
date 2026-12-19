import AppIntents
import Foundation
import MedataKit
import Navigation
import Platform
import Records
import SwiftUI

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
    /// The one event log, given to every writer so that each write is announced to every screen
    /// (records design, Data flow). Nil when `storage` is.
    private let eventLog: EventLog?
    private let artefacts: ArtefactStore
    /// Every deletion in the app (records design, Deletion). Nil when `storage` is.
    private let deletion: RecordDeletion?
    /// The export archive Settings builds (records design, Export). Nil when `storage` is.
    private let export: ExportArchive?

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
        let eventLog = storage.map { EventLog(storage: $0) }
        let artefacts = ArtefactStore(directory: directory)
        self.eventLog = eventLog
        self.artefacts = artefacts
        deletion = eventLog.map { RecordDeletion(log: $0, artefacts: artefacts, developerMode: developerMode) }
        let presets = Presets()
        // Each module's settings kept outside the database (records 12.1); dosing and glucose add theirs.
        let export = eventLog.map { ExportArchive(log: $0, artefacts: artefacts, settings: { presets.exportSettings }) }
        // An archive an interrupted export left behind (12.7).
        export?.sweep()
        self.export = export
        self.developerMode = developerMode
        if let eventLog {
            // Files a deletion could not remove, or did not reach before the app stopped (10.9).
            let sweep = FileSweep(log: eventLog, artefacts: artefacts)
            Task { await sweep.run() }
        }

        let router = Self.router
        AppDependencyManager.shared.add(dependency: router)

        #if DEBUG
        if let json = SeedRecords.json, let eventLog {
            do {
                try SeedRecords.store(json, in: eventLog)
            } catch {
                log.error("seed_records_failed")
            }
        }
        if let storage {
            SeedRecords.refuseDeletionIfAsked(storage)
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let eventLog, let deletion, let export {
                    RootTabs(entry: EntryContext(log: eventLog, presets: Presets()), deletion: deletion, export: export)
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
    }

    /// `Application Support/Medata/`. A Debug build takes another from `MEDATA_DIRECTORY`, so the
    /// UI tests can give it one that cannot be opened, and an empty one of its own when it is given
    /// records to store (`SeedRecords`).
    private static var dataDirectory: URL {
        #if DEBUG
        if SeedRecords.json != nil {
            return SeedRecords.emptyDirectory()
        }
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
