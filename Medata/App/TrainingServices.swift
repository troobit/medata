import Observation
import Platform
import Training

/// What training's pages work through: the stores of what developer mode collects. Made once, in
/// `AppData.init`, and given to the pages through the environment.
@Observable final class TrainingServices {
    let notes: NoteStore
    let entries: EstimationLogStore
    let bundles: BundleStore
    let weighed: WeighedStore
    /// What the Benchmark page follows.
    let benchmark: BenchmarkModel

    /// The log entries come before the bundles: `Delete collected data` goes in this order, and a
    /// bundle still being written is dropped once its log row has gone.
    var stores: [any CollectedKindStore] { [notes, entries, bundles, weighed] }

    init(storage: Storage) {
        notes = NoteStore(storage: storage)
        entries = EstimationLogStore(storage: storage)
        bundles = BundleStore(storage: storage)
        weighed = WeighedStore(storage: storage)
        benchmark = BenchmarkModel(storage: storage)
    }
}
