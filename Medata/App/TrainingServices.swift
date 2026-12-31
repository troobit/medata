import Observation
import Platform
import Training

/// What training's pages work through: the stores of what developer mode collects, and what a wired
/// pull copies and leaves. Made once, in `AppData.init`, and given to the pages through the environment.
@Observable final class TrainingServices {
    let notes: NoteStore
    let entries: EstimationLogStore
    let bundles: BundleStore
    let weighed: WeighedStore
    /// What is kept of each spoken request (voice 7.2).
    let spoken: SpokenRequestStore
    let outbox: Outbox
    let inbox: Inbox
    /// What the Benchmark page follows.
    let benchmark: BenchmarkModel

    /// The log entries come before the bundles: `Delete collected data` goes in this order, and a
    /// bundle still being written is dropped once its log row has gone.
    var stores: [any CollectedKindStore] { [notes, entries, bundles, weighed, spoken] }

    init(storage: Storage, developerMode: DeveloperMode) {
        notes = NoteStore(storage: storage)
        entries = EstimationLogStore(storage: storage)
        bundles = BundleStore(storage: storage)
        weighed = WeighedStore(storage: storage)
        spoken = SpokenRequestStore(storage: storage, developerMode: developerMode.reader)
        outbox = Outbox(storage: storage, notes: notes, spoken: spoken, developerMode: developerMode)
        inbox = Inbox(storage: storage, bundles: bundles)
        benchmark = BenchmarkModel(storage: storage)
    }
}
