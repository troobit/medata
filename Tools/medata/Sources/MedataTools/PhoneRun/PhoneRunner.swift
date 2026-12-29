import CryptoKit
import Estimation
import Foundation
import PhoneRun
import Training

/// One run of a model on the phone, from the Mac's side (training design, Phone runner).
struct PhoneRunner {
    static let app = "rtob.MeData.PhoneRunner"

    struct Outcome {
        var report: Report
        /// The stage that was under way and why the run ended; nothing for one that is done.
        var failure: String?
    }

    var corpus: Corpus
    /// The phone, with the runner as its app.
    var phone: Devicectl
    /// How long the phone may take to write its report of a run that was ended.
    var reportWait: Duration = .seconds(30)
    var say: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }

    func run(
        _ model: URL, as role: ModelRole, on attempt: UUID, units: Units, macUnits: Units, predictions: Int, limit: Int
    ) async throws -> Outcome {
        try phone.checkUnlocked()
        guard let bundle = try corpus.openBundle(attempt) else { throw Refusal("\(attempt): the corpus has no bundle of it") }
        if role == .depthCompletion, bundle.input.top.depth == nil { throw Refusal("\(attempt): the capture has no depth") }
        return try await URL.withTemporaryFolder { folder in
            // What the phone gets is made here first, so the Mac's own run reads the same files.
            let model = try SentModel(model, as: role, in: folder)
            let request = RunRequest(
                run: UUID(), role: role, model: model.name, units: units == .app ? Units(role.units) : units, predictions: predictions, limitSeconds: limit
            )
            let place = folder.appending(path: request.run.uuidString)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try JSONEncoder().encode(request).write(to: place.appending(path: RunFile.request))
            try CaptureBundle.write(bundle.input, context: bundle.context, to: place.appending(path: RunFile.capture))

            let started = Date.now
            let results = folder.appending(path: "results")
            try FileManager.default.createDirectory(at: results, withIntermediateDirectories: true)
            var record = try await PhoneRunRecord(
                time: started, attempt: attempt, request: request, model: model, macUnits: macUnits == .app ? Units(role.units) : macUnits,
                end: runOnPhone(request, model, place: place, results: results)
            )
            // Kept before the Mac's own run, which can fail or end this process.
            var report = try keep(record, results)
            if record.isDone {
                do {
                    try await record.compare(with: results.appending(path: RunFile.output), bundle, in: folder, say: say)
                } catch {
                    say("The run is kept, but not compared with the Mac: \(error)")
                }
                report = try keep(record, results)
            }
            return Outcome(report: report, failure: record.failure)
        }
    }

    // MARK: The phone

    /// Removes every model and every run from the runner.
    static func clear(_ phone: Devicectl) throws {
        try phone.checkUnlocked()
        try phone.launch(["--clear"], timeout: 60)
    }

    /// How a run on the phone ended, and what it recorded.
    struct End {
        var lines: [RunLine]
        /// Nothing where the last line says it.
        var reason: String?
    }

    /// Sends what the run needs, starts it, and brings back what it recorded and the phone's report of its end.
    private func runOnPhone(_ request: RunRequest, _ model: SentModel, place: URL, results: URL) async throws -> End {
        let there: [String]
        do {
            there = try phone.files(in: "Documents")
        } catch let error as Refusal where error.description.contains("ContainerLookupError") {
            throw Refusal("\(error)\nThe runner is not on the phone: `make phone-runner` installs it.")
        }
        if !there.contains(model.ready) {
            say("Copying the model, \(model.bytes / 1_000_000) MB")
            try phone.copy(model.file, to: "Documents/\(model.name)", bytes: model.bytes)
            let ready = results.appending(path: model.ready)
            try Data().write(to: ready)
            defer { try? ready.removeIfThere() }
            try phone.copy(ready, to: "Documents/\(model.ready)")
        }
        // Listed first, so that where it fails no capture is on the phone.
        let before = Set(try phone.crashLogs())
        try phone.copy(place, to: "Documents/\(request.run)")

        var failure: String?
        do {
            try phone.launch(["--run", request.run.uuidString], timeout: request.limitSeconds + 60)
        } catch is Devicectl.AppEnded {
            // The lines and the phone's report say more.
        } catch {
            failure = "\(error)"
        }
        var lines: [RunLine] = []
        do {
            let file = results.appending(path: RunFile.lines)
            try phone.copy(from: "Documents/\(request.run)/\(RunFile.lines)", to: file, bytes: nil)
            lines = try RunLine.lines(Data(contentsOf: file))
            try file.removeIfThere()
            if lines.last?.stage == .done {
                try phone.copy(from: "Documents/\(request.run)/\(RunFile.output)", to: results.appending(path: RunFile.output), bytes: nil)
            }
        } catch {
            failure = failure ?? "\(error)"
        }
        do {
            try phone.launch(["--remove", request.run.uuidString], timeout: 60)
        } catch {
            say("The run's files are still on the phone, and go at the next run: \(error)")
        }
        // A run that has an end says itself how it went. Of one that never started, `devicectl` has said why.
        guard lines.last?.stage.isEnd != true else { return End(lines: lines, reason: lines.last?.stage == .done ? failure : nil) }
        if lines.isEmpty, let failure { return End(lines: lines, reason: failure) }
        return End(lines: lines, reason: try await systemReport(since: before, in: results) ?? failure ?? Self.unknown(lines))
    }

    /// The memory left is said as it was: it may not be the cause.
    private static func unknown(_ lines: [RunLine]) -> String {
        let reason = "ended by the system, reason unknown"
        guard let least = lines.last?.leastAvailable, let start = lines.first?.available else { return reason }
        func megabytes(_ bytes: Int) -> String { (bytes / 1_000_000).formatted(.number.locale(Locale(identifier: "en_IE"))) }
        return "\(reason), \(megabytes(least)) MB of \(megabytes(start)) MB left at the last reading"
    }

    /// What the phone's own new report says of the runner's end, once there is one. The report is kept in `folder`.
    private func systemReport(since before: Set<String>, in folder: URL) async throws -> String? {
        say("The runner was ended. Waiting for the phone's report of it")
        let deadline = ContinuousClock.now + reportWait
        var seen = before
        while true {
            // A phone out of reach by now has none to give.
            for name in ((try? phone.crashLogs()) ?? []).sorted() where !seen.contains(name) {
                guard name.hasSuffix(".ips"), name.hasPrefix("JetsamEvent-") || name.hasPrefix("PhoneRunner-") else { continue }
                let file = folder.appending(path: name)
                do {
                    try phone.copy(crashLog: name, to: file)
                    if let reason = try SystemReport.reason(Data(contentsOf: file)) { return reason }
                    seen.insert(name)
                } catch {
                    // The phone may still be writing it, so it is read again.
                }
                try file.removeIfThere()
            }
            if ContinuousClock.now >= deadline { return nil }
            try await Task.sleep(for: min(.seconds(2), reportWait))
        }
    }

    // MARK: The corpus

    /// Keeps the run's report with the corpus, and gives it with a row for each run kept of the capture.
    private func keep(_ record: PhoneRunRecord, _ results: URL) throws -> Report {
        let runs = corpus[Corpus.phoneRuns(record.attempt)]
        let folder = runs.appending(path: record.request.run.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var report = record.report
        try report.json().write(to: folder.appending(path: "report.json"), options: .atomic)
        for file in try Corpus.files(in: results) where file.pathExtension == "ips" {
            try FileManager.default.moveItem(at: file, to: folder.appending(path: file.lastPathComponent))
        }
        report.tables.append(try KeptRun.table(of: runs))
        return report
    }
}

/// The model as the phone gets it: compiled, and named by the content of the file given (18.4).
struct SentModel {
    var version: String
    /// The first 16 digits of the SHA-256 over the paths and bytes of the file given.
    var checksum: String
    var file: URL
    var bytes: Int

    var name: String { "\(checksum).mlmodelc" }
    /// An empty file sent after the model, so that one cut short is sent again.
    var ready: String { "\(checksum).ready" }

    /// Compiles the model into `folder`, or copies a compiled one, and has it pass the load checks of its role.
    init(_ model: URL, as role: ModelRole, in folder: URL) throws {
        guard model.isThere else { throw Refusal("\(model.path(percentEncoded: false)): not there") }
        let isFolder = try model.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        guard isFolder, ["mlpackage", "mlmodelc"].contains(model.pathExtension) else {
            throw Refusal("\(model.lastPathComponent) is not the folder of an .mlpackage or an .mlmodelc")
        }
        checksum = String(try Self.checksum(model).prefix(16))
        file = folder.appending(path: "\(checksum).mlmodelc")
        if model.pathExtension == "mlmodelc" {
            try FileManager.default.copyItem(at: model, to: file)
        } else {
            let compiled = folder.appending(path: "compiled")
            try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
            try Self.compile(model, into: compiled)
            guard let made = try Corpus.files(in: compiled).first(where: { $0.pathExtension == "mlmodelc" }) else {
                throw Refusal("\(model.lastPathComponent) cannot be compiled")
            }
            try FileManager.default.moveItem(at: made, to: file)
        }
        do {
            version = try PhoneRun.identity(of: file, as: role).version
        } catch {
            throw Refusal("\(model.lastPathComponent) cannot be loaded: \(error)")
        }
        bytes = try Self.files(file).reduce(0) { try $0 + ($1.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    }

    /// As Xcode compiles the app's models.
    private static func compile(_ model: URL, into folder: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/xcrun")
        process.arguments = ["coremlcompiler", "compile", model.path(percentEncoded: false), folder.path(percentEncoded: false)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let wait = try process.start()
        let said = output.fileHandleForReading.readDataToEndOfFile()
        wait()
        guard process.terminationStatus == 0 else { throw Refusal(String(decoding: said, as: UTF8.self)) }
    }

    static func checksum(_ model: URL) throws -> String {
        var hash = SHA256()
        for (path, file) in try files(model) {
            hash.update(data: Data(path.utf8))
            hash.update(data: try Data(contentsOf: file, options: .mappedIfSafe))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The files of a folder by their paths in it, in order.
    private static func files(_ model: URL) throws -> [(path: String, file: URL)] {
        let root = model.path(percentEncoded: false)
        return try (FileManager.default.subpathsOfDirectory(atPath: root)).sorted().compactMap { path in
            let file = model.appending(path: path)
            return try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true ? (path, file) : nil
        }
    }
}

/// The phone's own report of how a process ended: a line about the report, then the report, each in JSON.
enum SystemReport {
    private struct Jetsam: Decodable {
        struct Memory: Decodable { var pageSize: Int }
        struct Ended: Decodable {
            var name: String
            var reason: String?
            var rpages: Int
            var lifetimeMax: Int?
        }
        var memoryStatus: Memory
        var processes: [Ended]
    }

    private struct Crash: Decodable {
        struct Termination: Decodable {
            var namespace: String
            var indicator: String?
        }
        var procName: String
        var termination: Termination
    }

    /// Why the runner was ended; nothing where the report is not of that. Throws where it cannot be read, as before it is all written.
    static func reason(_ report: Data) throws -> String? {
        guard let end = report.firstIndex(of: UInt8(ascii: "\n")) else { throw Refusal("the report is not whole") }
        let body = Data(report[report.index(after: end)...])
        if let jetsam = try? JSONDecoder().decode(Jetsam.self, from: body) {
            guard let runner = jetsam.processes.first(where: { $0.name == "PhoneRunner" && $0.reason != nil }), let reason = runner.reason else { return nil }
            func megabytes(_ pages: Int) -> Int { pages * jetsam.memoryStatus.pageSize / 1_000_000 }
            let most = runner.lifetimeMax.map { ", \(megabytes($0)) MB at most" } ?? ""
            return "ended by the system: \(reason), holding \(megabytes(runner.rpages)) MB\(most)"
        }
        let crash = try JSONDecoder().decode(Crash.self, from: body)
        guard crash.procName == "PhoneRunner" else { return nil }
        return "crashed: " + [crash.termination.namespace, crash.termination.indicator].compactMap(\.self).joined(separator: ", ")
    }
}
