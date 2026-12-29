import Platform
import Synchronization

/// How long an estimate waits for each run of a model (14.7), and which shape model still runs
/// (14.8). One is shared by every estimator and volume step whose shape models must not run together.
public final class ModelWait: Sendable {
    public static let standard: Duration = .seconds(30)

    private let limit: @Sendable () async -> Duration
    private let running = Mutex<ModelRole?>(nil)

    /// `limit` is asked as each run starts.
    public init(limit: @escaping @Sendable () async -> Duration = { ModelWait.standard }) {
        self.limit = limit
    }

    /// The limit of a run about to start. Throws where the caller is cancelled meanwhile, so that no
    /// model starts for a closed capture.
    func nextLimit() async throws -> Duration {
        let limit = await limit()
        try Task.checkCancellation()
        return limit
    }

    /// What `work` gives, which loads a model and runs it. Throws a `ShapeModelError` where it
    /// throws or is not done at the limit, and `CancellationError` where the caller is cancelled. A
    /// model cannot be stopped: one no longer waited for runs on, and only `work` holds it, so its
    /// memory is freed when it returns.
    func output<Output: Sendable>(
        of role: ModelRole, within limit: Duration, _ work: @escaping @Sendable () async throws -> Output
    ) async throws -> Output {
        let result: Result<Output, any Error>? = await Deadline.value(by: .now + limit) {
            do { return .success(try await work()) } catch { return .failure(error) }
        }
        try Task.checkCancellation()
        switch result {
        case .success(let output): return output
        case .failure: throw ShapeModelError(role: role, cause: .failed)
        case nil: throw ShapeModelError(role: role, cause: .timeout)
        }
    }

    /// Takes the place of the one shape model that may run. False where another has it.
    func claim(_ role: ModelRole) -> Bool {
        running.withLock { running in
            guard running == nil else { return false }
            running = role
            return true
        }
    }

    /// Called when the shape model that has the place returns, waited for or not.
    func release() {
        running.withLock { $0 = nil }
    }
}
