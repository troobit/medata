import Darwin
import Estimation
import Foundation
import Platform
import Synchronization
import Training

/// Runs one model on one capture and records how far it got (training 18, Phone runner). The runner
/// app and the Mac's tool give it the folder that holds the model, the request and the capture.
public struct PhoneRun: Sendable {
    private let folder: URL
    private let load: BundledModels.Load
    private let available: @Sendable () -> Int

    public init(folder: URL) {
        self.init(folder: folder, load: BundledModels.loadFile, available: LeastMemory.available)
    }

    init(folder: URL, load: @escaping BundledModels.Load, available: @escaping @Sendable () -> Int) {
        self.folder = folder
        self.load = load
        self.available = available
    }

    /// The identity of a compiled model that passes the load checks of its role; a throw is one that does not.
    public static func identity(of model: URL, as role: ModelRole) throws -> ModelIdentity {
        try RunModel(model, as: role, units: .app, load: BundledModels.loadFile).identity
    }

    /// What was asked for a run.
    public func request(_ run: UUID) throws -> RunRequest {
        try JSONDecoder().decode(RunRequest.self, from: Data(contentsOf: place(run).appending(path: RunFile.request)))
    }

    /// Runs the model, after deleting the folder of every other run. Each line is on disk before it is
    /// given to `line`. At the limit this returns, but the model, which cannot be stopped, runs on.
    public func run(_ request: RunRequest, line: @escaping @Sendable (RunLine) -> Void) async {
        try? remove { $0 != request.run }
        let memory = LeastMemory(available: available)
        let record = RunRecord(file: place(request.run).appending(path: RunFile.lines), available: available, memory: memory, line: line)
        await memory.during {
            let watching = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    record.addFall()
                }
            }
            defer { watching.cancel() }
            _ = await Deadline.value(by: .now + .seconds(request.limitSeconds)) { await work(request, record) }
            // Nothing is added to a run that is over.
            record.add(.limit)
        }
    }

    private func work(_ request: RunRequest, _ record: RunRecord) async {
        do {
            record.add(.started) { $0.runner = .current }
            let place = place(request.run)
            let photo = try CaptureBundle(contentsOf: place.appending(path: RunFile.capture)).input.top
            let model = try RunModel(folder.appending(path: request.model), as: request.role, units: request.units, load: load)

            let clock = ContinuousClock()
            record.add(.loading)
            let start = clock.now
            try await model.load()
            let loadTime = clock.now - start
            let mark = folder.appending(path: "\(request.model).loaded-\(model.units.rawValue)")
            let isFirstLoad = !FileManager.default.fileExists(atPath: mark.path(percentEncoded: false))
            try Data().write(to: mark)
            record.add(.loaded) { ($0.milliseconds, $0.isFirstLoad) = (loadTime.milliseconds, isFirstLoad) }

            var output: RunOutput?
            for number in 1...max(1, request.predictions) {
                record.add(.predicting(number))
                output = try await model.predict(photo)
                record.add(.predicted(number)) { $0.milliseconds = model.predictionTime.milliseconds }
            }
            record.add(.saving)
            try output?.encoded().write(to: place.appending(path: RunFile.output))
            record.add(.done)
        } catch {
            // Once the limit has passed the work is cancelled, and `limit` is the end.
            if !Task.isCancelled { record.add(.failed) { $0.error = "\(error)" } }
        }
    }

    /// Deletes a run's folder. The models stay.
    public func remove(_ run: UUID) throws {
        try remove { $0 == run }
    }

    /// Deletes everything, the models too. The `.ready` files go first, so that a model left half deleted is sent again.
    public func clear() throws {
        let files = try files()
        func isReady(_ file: URL) -> Bool { file.pathExtension == "ready" }
        for file in files.filter(isReady) + files.filter({ !isReady($0) }) { try FileManager.default.removeItem(at: file) }
    }

    private func remove(where isRemoved: (UUID) -> Bool) throws {
        for file in try files() {
            guard let run = UUID(uuidString: file.lastPathComponent), isRemoved(run) else { continue }
            try FileManager.default.removeItem(at: file)
        }
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    private func place(_ run: UUID) -> URL {
        folder.appending(path: run.uuidString, directoryHint: .isDirectory)
    }
}

extension Runner {
    /// This process.
    fileprivate static var current: Runner {
        var name = utsname()
        uname(&name)
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return Runner(
            stamp: BuildInfo.stamp, hasLargerLimit: Bundle.main.object(forInfoDictionaryKey: "MedataEntitlements") as? String == "PhoneRunner-IncreasedMemory",
            system: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            phone: withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        )
    }
}

extension ProcessInfo.ThermalState {
    fileprivate var name: String {
        switch self {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "\(rawValue)"
        }
    }
}

/// The lines of a run, in order. The first of `done`, `failed` and `limit` is the last.
private final class RunRecord: Sendable {
    /// The fall in the least memory left, in bytes, that is worth a line of its own.
    private static let fall = 50_000_000

    private struct State {
        var last: RunLine?
        var isOver = false
    }

    private let state = Mutex(State())
    private let file: URL
    private let available: @Sendable () -> Int
    private let memory: LeastMemory
    private let line: @Sendable (RunLine) -> Void

    init(file: URL, available: @escaping @Sendable () -> Int, memory: LeastMemory, line: @escaping @Sendable (RunLine) -> Void) {
        self.file = file
        self.available = available
        self.memory = memory
        self.line = line
        FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil)
    }

    func add(_ stage: RunLine.Stage, _ fill: (inout RunLine) -> Void = { _ in }) {
        state.withLock { state in
            var line = RunLine(stage: stage)
            fill(&line)
            write(line, &state)
            if stage.isEnd { state.isOver = true }
        }
    }

    /// Repeats the last line with the figures of now, where the least memory left has fallen far enough since it.
    func addFall() {
        state.withLock { state in
            guard let last = state.last, let before = last.leastAvailable, let now = memory.bytes, before - now >= Self.fall else { return }
            write(last, &state)
        }
    }

    private func write(_ line: RunLine, _ state: inout State) {
        guard !state.isOver else { return }
        var line = line
        let now = available()
        line.available = now > 0 ? now : nil
        line.leastAvailable = memory.bytes.map { now > 0 ? min($0, now) : $0 }
        line.peakFootprint = Self.peakFootprint()
        line.thermalState = ProcessInfo.processInfo.thermalState.name
        // A line that cannot be written is still given, and so printed.
        if let json = try? JSONEncoder().encode(line), let file = try? FileHandle(forWritingTo: file) {
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: json + Data("\n".utf8))
            try? file.synchronize()
            try? file.close()
        }
        state.last = line
        self.line(line)
    }

    /// The most memory the process has held since it started, as iOS counts it against the limit.
    private static func peakFootprint() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { info in
            info.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(task_self_trap(), task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.ledger_phys_footprint_peak) : nil
    }
}

extension Duration {
    fileprivate var milliseconds: Int { Int(self / .milliseconds(1)) }
}
