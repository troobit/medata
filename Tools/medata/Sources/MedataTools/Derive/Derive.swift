import ArgumentParser
import CoreGraphics
import Estimation
import Foundation
import GRDB
import ImageIO
import Training

/// `medata derive`: training labels, shape pairs and calibration samples from the corpus (15.10).
struct DeriveCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "derive", abstract: "Makes training labels, shape pairs and calibration samples from the corpus."
    )

    @OptionGroup var corpus: CorpusOption

    @Option(help: "The folder to write.")
    var out: URL

    func run() throws {
        var derive = Derive(corpus: try Corpus(corpus.folder), out: out)
        print(try derive.run().text)
    }
}

/// The corpus, for a command whose `--out` is not a report's JSON.
struct CorpusOption: ParsableArguments {
    @Option(name: .customLong("corpus"), help: "The corpus of captures. $MEDATA_CORPUS sets the default.")
    var folder: URL = SharedOptions.defaultCorpus(in: ProcessInfo.processInfo.environment)
}

struct Derive {
    enum Skip: String, CaseIterable, Error {
        case stub = "stub model"
        /// Of a capture that has a label source.
        case missingBundle = "missing bundle"
        case damagedBundle = "damaged bundle"
        case noLabel = "no food to label"
        case noDepth = "no usable depth"
        case noSurface = "no resting surface"
    }

    private enum Output: String {
        case labels, shape
    }

    private let corpus: Corpus
    private let out: URL
    private var skipped = SkipTally<Skip>()
    private var written: [Output: Int] = [:]
    private var samples: [CalibrationSample] = []

    init(corpus: Corpus, out: URL) {
        self.corpus = corpus
        self.out = out
    }

    /// Writes the three outputs in place of those of an earlier run.
    mutating func run() throws -> Report {
        for output in [Output.labels, .shape] { try out.appending(path: output.rawValue).removeIfThere() }
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for row in try corpus.index.read({ try CaptureRow.fetchAll($0, sql: "SELECT * FROM captures ORDER BY time, attempt") }) {
            // A decoded photo is tens of megabytes.
            try autoreleasepool {
                do { try derive(row) } catch let skip as Skip { skipped.add(skip) }
            }
        }
        try CalibrationSample.write(samples, in: out)
        return Report(
            tables: [
                Table(title: "derived", columns: ["output", "count"], rows: [
                    ["labelled captures", .integer(written[.labels] ?? 0)], ["shape pairs", .integer(written[.shape] ?? 0)],
                    ["calibration samples", .integer(samples.count)],
                ]),
            ],
            skipped: skipped
        )
    }

    private mutating func derive(_ row: CaptureRow) throws {
        guard ![row.segmenterSource, row.reconstructionSource, row.depthCompletionSource].contains(.stub) else { throw Skip.stub }
        let evidence = try Evidence(of: row, in: corpus)
        // A sample's volumes are the log entry's, so it needs no bundle.
        samples += evidence.samples

        let opened: CaptureBundle?
        do { opened = try corpus.openBundle(row.attempt) } catch { throw Skip.damagedBundle }
        guard let opened else {
            if evidence.hasLabelSource { throw Skip.missingBundle }
            return
        }
        let capture = DerivedCapture(row, opened)
        if let label = try capture.label(evidence) { try write(label, of: capture, to: .labels) } else { skipped.add(.noLabel) }
        try write(capture.shape(), of: capture, to: .shape)
    }

    private mutating func write(_ files: [String: Data], of capture: DerivedCapture, to output: Output) throws {
        let photo: Data
        do { photo = try capture.photo.get() } catch { throw Skip.damagedBundle }
        let folder = out.appending(path: "\(output.rawValue)/\(capture.row.attempt.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in files { try data.write(to: folder.appending(path: name)) }
        try photo.write(to: folder.appending(path: "photo.png"))
        written[output, default: 0] += 1
    }
}

/// What the index holds of a capture that says what its food was.
private struct Evidence {
    let row: CaptureRow
    /// Nothing where the phone's log has no entry this tool can read.
    let entry: EstimationLogEntry?
    let weighed: WeighedRecord?
    let corrections: [Correction]
    let remote: [RemoteRecord]

    init(of row: CaptureRow, in corpus: Corpus) throws {
        func texts(_ column: String, of table: String) throws -> [Data] {
            try corpus.index.read { db in
                try String.fetchAll(db, sql: "SELECT \(column) FROM \(table) WHERE attempt = ?", arguments: [row.attempt.uuidString])
            }.map { Data($0.utf8) }
        }
        let decoder = JSONDecoder()
        self.row = row
        entry = try texts("entry", of: "log_entries").first.flatMap { try? decoder.decode(EstimationLogEntry.self, from: $0) }
        weighed = try texts("record", of: "weighed").first.map { try decoder.decode(WeighedRecord.self, from: $0) }
        corrections = try texts("record", of: "corrections").first.map { try decoder.decode([Correction].self, from: $0) } ?? []
        remote = try texts("record", of: "remote_answers").map { try decoder.decode(RemoteRecord.self, from: $0) }
    }

    /// A relabel, a kept remote answer or a weighed record (15.10).
    var hasLabelSource: Bool {
        weighed != nil || remote.contains { $0.keptAnswer != nil } || corrections.contains { correction in
            switch correction.change {
            case .food, .keepEstimate: true
            default: false
            }
        }
    }

    func named(_ foods: [(number: Int, food: String?)]) -> NamedFoods {
        NamedFoods(foods, corrections: corrections, remote: remote, weighed: weighed)
    }

    /// One for each weighed food of the food list. Two rows of one food are one sample; where only
    /// one of them was weighed, nothing says which region it was.
    var samples: [CalibrationSample] {
        guard let entry, let weighed, let split = row.split else { return [] }
        // After a refusal the meal's rows are the remote answer's, which have no volume.
        let measured = entry.result == .estimate ? entry.foods : []
        let named = named(measured.map { ($0.number, $0.food) })
        return FoodList.foods.map(\.key).compactMap { food in
            let rows = weighed.foods.filter { $0.food == food }
            let grams = rows.compactMap(\.grams)
            guard !grams.isEmpty, grams.count == rows.count else { return nil }
            return CalibrationSample(
                capture: row.attempt.uuidString, use: row.use, split: split, source: "weighed", path: entry.path, food: food,
                grams: Double(grams.reduce(0, +)), volumes: entry.volumes(of: named.numbers(of: food))
            )
        }
    }
}

/// A capture with its bundle, as the training tools are to read it.
private final class DerivedCapture {
    let row: CaptureRow
    private let bundle: CaptureBundle

    init(_ row: CaptureRow, _ bundle: CaptureBundle) {
        self.row = row
        self.bundle = bundle
    }

    /// The pixels the phone's models were given, as a PNG (Q75).
    private(set) lazy var photo = Result { try PhotoDecoder.decode(bundle.input.top.photo).png() }

    /// `mask.png` and `label.json`; nothing where no region has a label.
    func label(_ evidence: Evidence) throws -> [String: Data]? {
        var reason: RefusalReason?
        if case .refused(let refused, _) = bundle.outcome { reason = refused }
        let found = reason == nil ? bundle.modelOutputs?.foods : nil
        let named = evidence.named((found?.foods ?? []).map { ($0.number, $0.key) })
        let labelled = named.regions.compactMap { region in named.label(of: region).map { (region: region, label: $0) } }
        guard !labelled.isEmpty else { return nil }

        let size = bundle.input.top.size
        var mask = LabelMask(size)
        if let found {
            let classes = Dictionary(uniqueKeysWithValues: found.foods.map { ($0.number, $0.index) })
            let channels = labelled.map { (classes[$0.region.number]!, $0.label.channel) }
            mask.paint(found.top, Dictionary(uniqueKeysWithValues: channels))
        } else {
            mask.paint(labelled.map { ($0.region.outline ?? [], $0.label.channel) })
        }
        return [
            "mask.png": try MealArtefacts.png(of: FoodMask(size: size, photo: size, classes: mask.channels)),
            "label.json": try description([
                "refusal_reason": .optional(reason?.rawValue), "regions": .json(labelled.map { ["class": $0.label.food, "source": $0.label.source] }),
            ]),
        ]
    }

    /// `shape.tensors` and `shape.json`: what the sensor measured, with the phone's own mask and resting surface.
    func shape() throws(Derive.Skip) -> [String: Data] {
        let top = bundle.input.top
        guard let mask = bundle.modelOutputs?.foods.top, let depth = top.depth,
              DepthUse.isUsable(hasDepthSensor: bundle.input.settings.hasDepthSensor, mask: mask, depth: depth)
        else { throw .noDepth }
        guard let plane = RestingSurface.find(mask: mask, lens: top.lens, in: .depth(depth), card: bundle.input.card)?.plane else { throw .noSurface }

        let distances = depth.distances
        let shape = [depth.size.height, depth.size.width]
        let tensors = TensorFile([
            .init("depth", shape: shape, float32: distances.map { $0.isFinite ? $0 / 1000 : 0 }),
            // A pixel with no distance is no reading, whatever the sensor says of it.
            .init("confidence", shape: shape, uint8: Data(zip(distances, depth.confidences).map { $0.isFinite ? $1 : 0 })),
            .init("food", shape: [mask.size.height, mask.size.width], uint8: mask.classes),
            .init("plane", shape: [4], float32: [plane.normal.x, plane.normal.y, plane.normal.z, plane.offset / 1000].map(Float.init)),
            .init("lens", shape: [4], float32: [depth.lens.fx, depth.lens.fy, depth.lens.cx, depth.lens.cy].map(Float.init)),
        ])
        do { return ["shape.tensors": try tensors.encoded(), "shape.json": try description([:])] } catch { throw .damagedBundle }
    }

    /// The members both descriptions have, and the output's own. The readers ask for each, so one with no value is null.
    private func description(_ members: [String: Cell]) throws -> Data {
        let shared: [String: Cell] = [
            "capture": .text(row.attempt.uuidString), "use": .optional(row.use?.rawValue),
            "food_list_version": .text(bundle.manifest.foodListVersion),
        ]
        return try JSONEncoder.file.encode(shared.merging(members) { $1 }) + Data("\n".utf8)
    }
}

extension NamedFoods.Label {
    /// The segmenter's channel for the food, which is one of the food list.
    fileprivate var channel: UInt8 { UInt8(FoodList.index(of: food)!) }
}

/// The food-list channel of each labelled pixel of a photo, and 255 for every other.
private struct LabelMask {
    private let size: PixelSize
    private(set) var channels: [UInt8]

    init(_ size: PixelSize) {
        self.size = size
        channels = [UInt8](repeating: 255, count: size.count)
    }

    /// The classes of the phone's mask named, each as its channel.
    mutating func paint(_ mask: FoodMask, _ named: [Int: UInt8]) {
        var channel = [UInt8](repeating: 255, count: 256)
        for (index, value) in named { channel[index] = value }
        let classes = mask.indices
        let columns = (0..<size.width).map { $0 * mask.size.width / size.width }
        for y in 0..<size.height {
            let row = y * mask.size.height / size.height * mask.size.width
            for x in 0..<size.width { channels[y * size.width + x] = channel[Int(classes[row + columns[x]])] }
        }
    }

    /// Outlines in the photo's unit square. The largest is first, so a food that lies on another stays in sight.
    mutating func paint(_ outlines: [(points: [PixelPoint], channel: UInt8)]) {
        let areas = outlines.map { outline in (pixels: pixels(inside: outline.points), outline.channel) }
        for (pixels, channel) in areas.sorted(by: { $0.pixels.count > $1.pixels.count }) {
            for pixel in pixels { channels[pixel] = channel }
        }
    }

    /// The pixels whose centre is inside an outline, by where each row of centres crosses its edges.
    private func pixels(inside outline: [PixelPoint]) -> [Int] {
        let points = outline.map { (x: $0.x * Double(size.width), y: $0.y * Double(size.height)) }
        return (0..<size.height).flatMap { row -> [Int] in
            let y = Double(row) + 0.5
            let crossings = points.indices.compactMap { index -> Double? in
                let (a, b) = (points[index], points[(index + 1) % points.count])
                return (a.y > y) == (b.y > y) ? nil : a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)
            }.sorted()
            return stride(from: 0, to: crossings.count - 1, by: 2).flatMap { pair -> Range<Int> in
                let start = max(0, Int((crossings[pair] - 0.5).rounded(.up)))
                return start..<max(start, min(size.width, Int((crossings[pair + 1] - 0.5).rounded(.up))))
            }.map { row * size.width + $0 }
        }
    }
}

extension DecodedPhoto {
    fileprivate func png() throws -> Data {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw Refusal("no PNG can be written") }
        CGImageDestinationAddImage(file, try image(), nil)
        guard CGImageDestinationFinalize(file) else { throw Refusal("a photo cannot be written as a PNG") }
        return data as Data
    }
}
