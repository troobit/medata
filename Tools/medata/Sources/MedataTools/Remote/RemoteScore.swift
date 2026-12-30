import ArgumentParser
import Estimation
import Foundation
import GRDB
import RemoteEstimation
import Training

/// `medata remote-score`: sends captures of the corpus to one remote model with the request the
/// phone sends, keeps each answer, and scores it in both ways beside the phone's own figure (8.6 to 8.10).
struct RemoteScoreCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "remote-score", abstract: "Sends captures to one remote model and scores its answers."
    )

    @Option(help: "The remote model, by its entry in the build's list.")
    var model: String

    @Flag(help: "Makes no call, and reports from the answers kept.")
    var offline = false

    @Argument(help: "The attempts to score; all of the corpus without any.")
    var attempts: [UUID] = []

    @OptionGroup var shared: SharedOptions

    func run() async throws {
        try await run(environment: ProcessInfo.processInfo.environment)
    }

    /// The key is looked for before a capture is read, so without one nothing is sent (8.9).
    func run(environment: [String: String], resources: URL = Datasets.resources) async throws {
        let model = try RemoteScore.entry(model, in: resources)
        let client = offline ? nil : ProviderClient(provider: model.provider, key: try RemoteScore.key(for: model.provider, in: environment))
        let score = RemoteScore(model: model, client: client, order: RemoteScore.incumbentOrder(in: resources))
        try shared.publish(try await score.report(attempts, in: try Corpus(shared.corpus)))
    }
}

/// An answer as it is kept in the corpus, at `remote/<attempt>/<model identifier>/<request checksum>.json`.
/// It holds the request's body, which has no key, and never a header (8.9).
struct KeptAnswer: Codable {
    var attempt: UUID
    /// The model's identifier.
    var model: String
    /// The method whose volumes the request carried; nothing after a refusal, which sends none (8.10).
    var method: String?
    /// The body, whose SHA-256 names the file.
    var request: String
    /// With the latency, the tokens the provider counted, the answer's text and how the request ended.
    var record: RemoteRecord
    /// The answer where it was valid, its outlines on the photo as it is kept.
    var answer: RemoteAnswer?
}

/// A kept answer's row in the index.
struct RemoteScoreRow: IndexRow {
    static let databaseTableName = "remote_scores"

    var attempt: UUID
    var model: String
    var requestSha256: String
    var method: String?
    /// The incumbent order now chooses another method for the capture (8.10).
    var rescore = false
    var outcome: String
    var latencyMs: Int?
    /// Nothing: a provider reports tokens, which the kept file holds, and no cost.
    var cost: Double?
    /// The kept answer's path in the corpus.
    var file: String
}

struct RemoteScore {
    enum Skip: String, CaseIterable {
        case notInTheCorpus = "not in the corpus"
        case usedForTraining = "used for training"
        case stubModel = "stub model"
        case missingBundle = "missing bundle"
        case notReplayable = "not replayable"
        /// An error, or a refusal the phone sends nothing after.
        case nothingToSend = "nothing to send"
        case noKeptAnswer = "no kept answer"
    }

    var model: RemoteModel
    /// Nothing offline: no call is made, and the report is of the answers kept.
    var client: (any RemoteEstimating)?
    /// The incumbent order, which chooses whose volumes a request carries.
    var order: EstimateOrder

    /// The longest an answer is waited for, which is the provider client's own limit.
    static let timeout = Duration.seconds(60)

    // MARK: what the command reads

    static func entry(_ id: String, in resources: URL) throws -> RemoteModel {
        let models = try RemoteModelList(Data(contentsOf: resources.appending(path: "remote-models.json"))).models
        guard let model = models.first(where: { $0.id == id }) else {
            throw Refusal("\(id): not in the build's list of remote models, which has \(models.map(\.id).joined(separator: ", "))")
        }
        return model
    }

    /// The provider's key, from the environment alone. It goes to the client and nowhere else (8.9).
    static func key(for provider: RemoteProvider, in environment: [String: String]) throws(Refusal) -> String {
        let name = switch provider {
        case .anthropic: "ANTHROPIC_API_KEY"
        case .openai: "OPENAI_API_KEY"
        }
        guard let key = environment[name], !key.isEmpty else { throw Refusal("\(name) is not set; nothing was sent") }
        return key
    }

    /// The order the build ships, or the default order.
    static func incumbentOrder(in resources: URL) -> EstimateOrder {
        EstimateOrder.bundled(try? Data(contentsOf: resources.appending(path: "estimate-order.json")))
    }

    // MARK: the report

    /// What one capture's answer is, once it is known whether one is kept.
    private struct Answered {
        var kept: KeptAnswer
        var row: RemoteScoreRow
        var wasCalled: Bool
    }

    private struct Errors {
        var remote: [Double] = []
        var device: [Double] = []
    }

    private struct Naming {
        var foods = 0
        var remote = 0
        var device = 0
    }

    func report(_ named: [UUID], in corpus: Corpus) async throws -> Report {
        let (attempts, missing) = try corpus.captures(named)
        let rows = Dictionary(uniqueKeysWithValues: try await corpus.index.read { try CaptureRow.fetchAll($0) }.map { ($0.attempt, $0) })
        let weighed = Dictionary(uniqueKeysWithValues: try corpus.weighedCaptures().map { ($0.row.attempt, $0) })
        let corrections = try corpus.stored([Correction].self, in: "corrections").values
        let replay = Replay(order: order)

        var skipped = SkipTally<Skip>()
        for _ in 0..<missing { skipped.add(.notInTheCorpus) }
        var (captures, stale): ([[Cell]], [[Cell]]) = ([], [])
        var (records, calls): ([RemoteRecord], Int) = ([], 0)
        var errors: [BenchmarkKey: Errors] = [:]
        var naming: [CapturePath: Naming] = [:]

        for attempt in attempts {
            guard let row = rows[attempt] else { continue }
            let name = Cell.text(attempt.uuidString)
            func leaveOut(_ reason: Skip, _ detail: String? = nil) {
                skipped.add(reason)
                captures.append([name, .text(reason.rawValue), .optional(detail), .absent, .absent, .absent, .absent])
            }
            if row.use == .training {
                leaveOut(.usedForTraining)
                continue
            }
            if row.isStub {
                leaveOut(.stubModel)
                continue
            }
            do {
                guard let bundle = try corpus.openBundle(attempt) else {
                    leaveOut(.missingBundle)
                    continue
                }
                let made = try await replay.run(bundle)
                guard made.outcome.isSent else {
                    leaveOut(.nothingToSend, made.outcome.failure)
                    continue
                }
                let database = try replay.database(for: bundle)
                let (answered, others) = try await answer(to: made, database: database, in: corpus)
                for other in others where other.rescore {
                    stale.append([name, .optional(other.method), .optional(made.outcome.chosenMethod), .text(other.requestSha256)])
                }
                guard let answered else {
                    if others.contains(where: \.rescore) {
                        captures.append([name, "rescore", .absent, .optional(made.outcome.chosenMethod), .absent, .absent, .absent])
                    } else {
                        leaveOut(.noKeptAnswer)
                    }
                    continue
                }
                let record = answered.kept.record
                records.append(record)
                calls += answered.wasCalled ? 1 : 0
                captures.append([
                    name, answered.wasCalled ? "called" : "kept", .optional(record.reason), .optional(answered.row.method),
                    .text(record.outcome.rawValue), .integer(record.durationMs), .text(answered.row.requestSha256),
                ])
                guard case .estimate(let estimate) = made.outcome, let answer = answered.kept.answer else { continue }

                // Only a weighed capture kept out of calibration has an error (7.6).
                if let capture = weighed[attempt], capture.standing == nil, let truth = capture.record?.carbohydrate,
                   let device = estimate.totals.carbohydrate {
                    for way in [RemoteWay.whole, .named] {
                        guard let total = Self.total(applying: answer, way, to: estimate, of: made.input, record: record, database: database) else { continue }
                        let key = BenchmarkKey(path: estimate.path, method: way.rawValue)
                        errors[key, default: Errors()].remote.append(abs(total - truth))
                        errors[key, default: Errors()].device.append(abs(device - truth))
                    }
                }
                if row.split != .fit {
                    let changes = (corrections[attempt] ?? []).filter { $0.change != .keepEstimate(row: $0.change.row ?? 0) }
                    let foods = NamedFoods(estimate.foods.map { ($0.number, $0.food) }, corrections: changes, remote: [], weighed: nil)
                    // A food outside the food list is one no answer can name (Q60).
                    for region in foods.regions where region.isUsers && !region.isRemoved {
                        guard let food = region.food, FoodList.index(of: food) != nil else { continue }
                        naming[estimate.path, default: Naming()].foods += 1
                        naming[estimate.path, default: Naming()].remote += answer.foods.contains { $0.number == region.number && $0.closest == food } ? 1 : 0
                        naming[estimate.path, default: Naming()].device += region.estimated == food ? 1 : 0
                    }
                }
            } catch {
                leaveOut(.notReplayable, "\(error)")
            }
        }

        let identifier = Cell.text(model.modelIdentifier)
        let figures = CapturePath.allCases.flatMap { path in
            [RemoteWay.whole, .named].compactMap { way -> [Cell]? in
                guard let errors = errors[BenchmarkKey(path: path, method: way.rawValue)] else { return nil }
                let (remote, device) = (errors.remote.mean, errors.device.mean)
                return [
                    identifier, .text(path.rawValue), .text(way.rawValue), .integer(errors.remote.count), .optional(remote), .optional(device),
                    .text(Self.verdict(remote: remote, device: device, n: errors.remote.count)),
                ]
            }
        }
        func mean(_ tokens: [Int]) -> Double? { tokens.map(Double.init).mean }
        return Report(
            tables: [
                Table(title: "captures", columns: ["attempt", "status", "reason", "method", "outcome", "latency_ms", "request_sha256"], rows: captures),
                Table(title: "rescore", columns: ["attempt", "method", "chosen_method", "request_sha256"], rows: stale),
                Table(
                    title: "answers",
                    columns: ["model", "answers", "calls", "invalid_share", "median_latency_ms", "cost_per_call", "input_tokens", "output_tokens"],
                    rows: [[
                        identifier, .integer(records.count), .integer(calls),
                        .optional(records.isEmpty ? nil : Double(records.count { $0.outcome == .invalid }) / Double(records.count)),
                        .optional(records.map { Double($0.durationMs) }.median), .absent, .optional(mean(records.compactMap(\.inputTokens))),
                        .optional(mean(records.compactMap(\.outputTokens))),
                    ]]
                ),
                Table(title: "naming", columns: ["model", "path", "foods", "named_correctly", "on_device_named_correctly"], rows: CapturePath.allCases.compactMap { path in
                    naming[path].map { [identifier, .text(path.rawValue), .integer($0.foods), .number(Double($0.remote) / Double($0.foods)), .number(Double($0.device) / Double($0.foods))] }
                }),
                Table(
                    title: "figures", columns: ["model", "path", "way", "captures", "mean_absolute_error", "on_device_mean_absolute_error", "verdict"],
                    rows: figures
                ),
            ],
            skipped: skipped, statement: Report.weighedByChoice
        )
    }

    /// The carbohydrate total of an estimate with an answer applied to it in one way, as the phone applies it (estimation 12.12).
    static func total(
        applying answer: RemoteAnswer, _ way: RemoteWay, to estimate: Estimate, of input: CaptureInput, record: RemoteRecord, database: FoodDatabase
    ) -> Double? {
        var draft = MealDraft(estimate: estimate, input: input, remote: record)
        draft.apply(answer, way: way, by: .order, database: database)
        return MealState(estimate: draft.estimate, corrections: draft.corrections, database: database).totals.carbohydrate
    }

    /// `eligible` where the answer's error is no greater than the phone's on the same captures (8.7).
    static func verdict(remote: Double?, device: Double?, n: Int) -> String {
        switch Verdict.of(candidate: remote, incumbent: device, n: n) {
        case .worse: "not eligible"
        case .notWorse: "eligible"
        case .notMeasured: Verdict.notMeasured.rawValue
        }
    }

    // MARK: one capture's answer

    /// The answer to the request the phone would send of this attempt: the one kept for that very
    /// request, or with a client a new one, which takes the place of every other kept for the
    /// capture and the model. With it, the other rows the index has for them, each marked for
    /// rescoring where its request carried another method's volumes (8.8, 8.10).
    private func answer(to made: AttemptRecord, database: FoodDatabase, in corpus: Corpus) async throws -> (Answered?, others: [RemoteScoreRow]) {
        let attempt = made.input.attempt
        let request = try RemoteRequest(input: made.input, outcome: made.outcome, scaleAtSurface: made.scaleAtSurface, database: database)
        let body = try ProviderClient.body(request, for: model)
        let (checksum, method) = (body.sha256, made.outcome.chosenMethod)
        var others = try await corpus.index.read { [model] db in
            try RemoteScoreRow.fetchAll(
                db, sql: "SELECT * FROM remote_scores WHERE attempt = ? AND model = ? ORDER BY request_sha256",
                arguments: [attempt.uuidString, model.modelIdentifier]
            )
        }
        var answered: Answered?

        if let index = others.firstIndex(where: { $0.requestSha256 == checksum && corpus[$0.file].isThere }) {
            var row = others.remove(at: index)
            var kept = try Self.kept(row, in: corpus)
            // The same bytes were sent for the method now chosen, so nothing is asked again.
            if row.method != method || row.rescore {
                (row.method, row.rescore, kept.method) = (method, false, method)
                try JSONEncoder.file.encode(kept).write(to: corpus[row.file], options: .atomic)
                try await corpus.index.write { [row] in try row.update($0) }
            }
            answered = Answered(kept: kept, row: row, wasCalled: false)
        } else if let client {
            let settings = RemoteSettings(isOn: true, model: model, hasKey: true, timeout: Self.timeout)
            guard let result = await RemoteRunner(client: client).run(made, settings: settings, database: database) else {
                throw Refusal("its request could not be sent")
            }
            let kept = KeptAnswer(
                attempt: attempt, model: model.modelIdentifier, method: method, request: String(decoding: body, as: UTF8.self),
                record: result.record, answer: result.answer
            )
            let row = RemoteScoreRow(
                attempt: attempt, model: model.modelIdentifier, requestSha256: checksum, method: method, outcome: result.record.outcome.rawValue,
                latencyMs: result.record.durationMs, file: "remote/\(attempt.uuidString)/\(model.modelIdentifier)/\(checksum).json"
            )
            try FileManager.default.createDirectory(at: corpus[row.file].deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.file.encode(kept).write(to: corpus[row.file], options: .atomic)
            try await corpus.index.write { [model] db in
                try db.execute(sql: "DELETE FROM remote_scores WHERE attempt = ? AND model = ?", arguments: [attempt.uuidString, model.modelIdentifier])
                try row.insert(db)
            }
            for other in others { try corpus[other.file].removeIfThere() }
            others = []
            answered = Answered(kept: kept, row: row, wasCalled: true)
        }

        for index in others.indices where others[index].rescore != (others[index].method != method) {
            others[index].rescore.toggle()
            try await corpus.index.write { [row = others[index]] in try row.update($0) }
        }
        // With no call to make, an answer to another request with the same method's volumes is the one to report.
        if answered == nil, let index = others.firstIndex(where: { !$0.rescore && corpus[$0.file].isThere }) {
            let row = others.remove(at: index)
            answered = Answered(kept: try Self.kept(row, in: corpus), row: row, wasCalled: false)
        }
        return (answered, others)
    }

    static func kept(_ row: RemoteScoreRow, in corpus: Corpus) throws -> KeptAnswer {
        do {
            return try JSONDecoder().decode(KeptAnswer.self, from: Data(contentsOf: corpus[row.file]))
        } catch {
            throw Refusal("its kept answer cannot be read: \(row.file)")
        }
    }
}

extension EstimateOutcome {
    /// Whether a command sends a remote model the request of this outcome: as the phone does, but
    /// for an error, which here is the Mac's own and not one the phone had.
    var isSent: Bool {
        if case .failed = self { false } else { allowsRemote }
    }

    /// The method whose volumes the estimate shows; nothing after a refusal or an error.
    var chosenMethod: String? {
        if case .estimate(let estimate) = self { estimate.chosenMethod?.rawValue } else { nil }
    }
}

extension Change {
    /// The row a change of one row is of.
    var row: Int? {
        switch self {
        case .food(let row, _, _), .amount(let row, _), .remove(let row), .restore(let row), .keepEstimate(let row), .add(let row, _, _): row
        case .portion, .split, .merge, .remote: nil
        }
    }
}

extension [Double] {
    /// Nothing for an empty list.
    var mean: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }
}
