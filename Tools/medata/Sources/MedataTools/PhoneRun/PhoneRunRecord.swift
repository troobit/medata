import Estimation
import Foundation
import PhoneRun
import Training

/// What came of one run, and its report (18.7 to 18.10).
struct PhoneRunRecord {
    enum Skip: String, CaseIterable {
        case noFoods = "no recorded foods"
        case noDepth = "no usable depth"
        case noSurface = "no resting surface in the depth"
        case unmeasured = "an output without food or resting surface"
    }

    var time: Date
    var attempt: UUID
    var request: RunRequest
    var model: SentModel
    var macUnits: Units
    var end: PhoneRunner.End
    private var difference: Difference?
    private var sameClass: Double?
    private var volumes: [[Cell]] = []
    private var skipped = SkipTally<Skip>()

    init(time: Date, attempt: UUID, request: RunRequest, model: SentModel, macUnits: Units, end: PhoneRunner.End) {
        self.time = time
        self.attempt = attempt
        self.request = request
        self.model = model
        self.macUnits = macUnits
        self.end = end
    }

    var isDone: Bool { ended == "done" }

    /// `done`, or why the run ended.
    private var ended: String {
        if let reason = end.reason { return reason }
        guard let last = end.lines.last else { return "no line was recorded" }
        return switch last.stage {
        case .failed: "failed: \(last.error ?? "")"
        case .limit: "limit of \(request.limitSeconds) s"
        default: last.stage.rawValue
        }
    }

    /// The stage under way when the run ended.
    private var lastStage: String {
        end.lines.last { !$0.stage.isEnd || $0.stage == .done }?.stage.rawValue ?? "launch"
    }

    var failure: String? { isDone ? nil : "not done, at the stage `\(lastStage)`: \(ended)" }

    // MARK: Beside the Mac

    /// Runs the model on the Mac and compares the two outputs; for a shape model, their volumes too.
    /// A model that fails on the Mac leaves the phone's figures as they are.
    mutating func compare(with file: URL, _ bundle: CaptureBundle, in folder: URL, say: (String) -> Void) async throws {
        let phone = try RunOutput(contentsOf: file, photo: bundle.input.top)
        var request = request
        (request.units, request.predictions) = (macUnits, 1)
        await PhoneRun(folder: folder).run(request) { _ in }
        let place = folder.appending(path: request.run.uuidString)
        let last = RunLine.lines(try Data(contentsOf: place.appending(path: RunFile.lines))).last
        var mac: RunOutput?
        if last?.stage == .done {
            mac = try RunOutput(contentsOf: place.appending(path: RunFile.output), photo: bundle.input.top)
        } else {
            say("The model is not done on the Mac, so nothing is compared: \(last?.error ?? last?.stage.rawValue ?? "it did not start")")
        }
        difference = mac.flatMap { Difference(of: phone, from: $0) }
        if case .scores(let phone) = phone, case .scores(let mac)? = mac { sameClass = Self.sameClass(phone, mac) }
        if case .depth(let phone) = phone {
            var macImage: DepthImage?
            if case .depth(let image)? = mac { macImage = image }
            measure(phone, macImage, bundle)
        }
    }

    /// The share of pixels whose highest score is of the same class in both.
    static func sameClass(_ one: ClassScores, _ other: ClassScores) -> Double? {
        guard one.size == other.size, one.classes == other.classes else { return nil }
        var same = 0
        for y in 0..<one.size.height {
            for x in 0..<one.size.width where one.highestClass(x: x, y: y) == other.highestClass(x: x, y: y) { same += 1 }
        }
        return Double(same) / Double(one.size.count)
    }

    /// Each food's volume from each output, as `shape-volumes` measures a depth image, against the capture's own depth.
    private mutating func measure(_ phone: DepthImage, _ mac: DepthImage?, _ bundle: CaptureBundle) {
        guard let mask = bundle.modelOutputs?.foods.top else { return skipped.add(.noFoods) }
        guard let depth = bundle.input.top.depth, DepthUse.isUsable(hasDepthSensor: bundle.input.settings.hasDepthSensor, mask: mask, depth: depth) else {
            return skipped.add(mask.indices.contains { FoodList.isFoodArea(Int($0)) } ? .noDepth : .noFoods)
        }
        guard let target = try? ShapeTarget(depth: depth, mask: mask) else { return skipped.add(.noSurface) }
        let onPhone = target.volumes(of: phone)
        let onMac = mac.flatMap { target.volumes(of: $0) }
        if onPhone == nil || (mac != nil && onMac == nil) { skipped.add(.unmeasured) }
        volumes = target.foods.map { food in
            func cell(_ volumes: [Int: Double]?) -> Cell { .optional(volumes.map { $0[food] ?? 0 }) }
            return [
                .text(FoodList.channelNames[food]), cell(onPhone?.own), cell(onMac?.own), cell(onPhone?.trueScale), cell(onMac?.trueScale),
                cell(target.volumes),
            ]
        }
    }

    // MARK: The report

    var report: Report {
        let (first, last) = (end.lines.first, end.lines.last)
        let loaded = end.lines.last { $0.stage == .loaded }
        let runner = first?.runner
        // A line that a fall of memory repeats has the figure again.
        var predictions: [Int: Int] = [:]
        for line in end.lines {
            if case .predicted(let number) = line.stage { predictions[number] = line.milliseconds }
        }
        func megabytes(_ bytes: Int?) -> Cell { .optional(bytes.map { Double($0) / 1_000_000 }) }
        func yesNo(_ value: Bool?) -> Cell { .optional(value.map { $0 ? "yes" : "no" }) }
        return Report(
            tables: [
                Table(
                    title: "run",
                    columns: ["time", "run", "capture", "role", "model", "checksum", "units", "mac_units", "predictions", "limit_s"],
                    rows: [[
                        .text(time.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))), .text(request.run.uuidString), .text(attempt.uuidString), .text(request.role.rawValue),
                        .text(model.version), .text(model.checksum), .text(request.units.rawValue), .text(macUnits.rawValue),
                        .integer(request.predictions), .integer(request.limitSeconds),
                    ]]
                ),
                Table(
                    title: "runner", columns: ["stamp", "larger_memory_limit", "phone", "ios", "thermal_state_at_start", "thermal_state_at_end"],
                    rows: [[
                        .optional(runner?.stamp), yesNo(runner?.hasLargerLimit), .optional(runner?.phone), .optional(runner?.system),
                        .optional(first?.thermalState), .optional(last?.thermalState),
                    ]]
                ),
                Table(
                    title: "figures",
                    columns: [
                        "last_stage", "load_ms", "first_load", "most_held_mb", "mb_left_at_start (camera off)", "least_mb_left (camera off)", "ended",
                    ],
                    rows: [[
                        .text(lastStage), .optional(loaded?.milliseconds.map(Double.init)), yesNo(loaded?.isFirstLoad), megabytes(last?.peakFootprint),
                        megabytes(first?.available), megabytes(last?.leastAvailable), .text(ended),
                    ]]
                ),
                Table(
                    title: "predictions", columns: ["prediction", "milliseconds"],
                    rows: predictions.sorted { $0.key < $1.key }.map { [.integer($0.key), .integer($0.value)] }
                ),
                Table(
                    title: "difference", columns: ["phone_units", "mac_units", "values", "largest_difference", "mean_difference", "same_class"],
                    rows: difference.map { [[.text(request.units.rawValue), .text(macUnits.rawValue)] + $0.cells + [.optional(sameClass)]] } ?? []
                ),
                Table(
                    title: "volumes",
                    columns: ["food", "phone_cm3", "mac_cm3", "phone_true_scale_cm3", "mac_true_scale_cm3", "depth_cm3"], rows: volumes
                ),
            ],
            skipped: skipped
        )
    }
}

/// A run's report as it was kept, as far as its row needs it.
struct KeptRun: Decodable {
    private struct Run: Decodable { var time, role, model, units, mac_units: String }
    private struct Prediction: Decodable { var milliseconds: Double }
    private struct Compared: Decodable { var mean_difference: Double? }

    private struct Figures: Decodable {
        var last_stage, ended: String
        var load_ms, most_held_mb, left: Double?
        var first_load: String?

        enum CodingKeys: String, CodingKey {
            case last_stage, ended, load_ms, most_held_mb, first_load
            case left = "least_mb_left (camera off)"
        }
    }

    private var run: [Run]
    private var figures: [Figures]
    private var predictions: [Prediction]
    private var difference: [Compared]

    /// A row for each run kept in the folder, by time.
    static func table(of folder: URL) throws -> Table {
        let kept = try Corpus.files(in: folder).map { try JSONDecoder().decode(KeptRun.self, from: Data(contentsOf: $0.appending(path: "report.json"))) }
        return Table(
            title: "runs",
            columns: [
                "time", "role", "model", "units", "last_stage", "ended", "load_ms", "first_load", "prediction_ms", "most_held_mb", "least_mb_left (camera off)", "mac_units",
                "mean_difference",
            ],
            rows: kept.flatMap(\.rows).sorted { $0.time < $1.time }.map(\.cells)
        )
    }

    private var rows: [(time: String, cells: [Cell])] {
        zip(run, figures).map { run, figures in
            // A model's error can be pages long.
            let ended = figures.ended.count > 120 ? figures.ended.prefix(120) + "…" : figures.ended
            return (run.time, [
                .text(run.time), .text(run.role), .text(run.model), .text(run.units), .text(figures.last_stage),
                .text(ended.replacing("\n", with: " ")), .optional(figures.load_ms), .optional(figures.first_load), .optional(Self.median(predictions.map(\.milliseconds))), .optional(figures.most_held_mb),
                .optional(figures.left), .text(run.mac_units), .optional(difference.first?.mean_difference),
            ])
        }
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let (sorted, middle) = (values.sorted(), values.count / 2)
        return values.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
