import ArgumentParser
import Estimation
import Foundation
import RemoteEstimation
import TabularData
import Training

/// `medata outside-check`: how much of the weighed food of `vlm_food_benchmark`, photos from outside
/// the corpus, the build's segmenter names, and a remote model with it (2.8). Its report holds no
/// corpus figure, and no answer is kept.
struct OutsideCheckCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "outside-check", abstract: "Checks the segmenter, and a remote model, on weighed food from outside the corpus."
    )

    @Option(help: "A remote model to check as well, by its entry in the build's list.")
    var model: String?

    @OptionGroup var shared: SharedOptions

    func run() async throws {
        let resources = Datasets.resources
        let remote = try model.map { id -> (RemoteModel, any RemoteEstimating) in
            let entry = try RemoteScore.entry(id, in: resources)
            let key = try RemoteScore.key(for: entry.provider, in: ProcessInfo.processInfo.environment)
            return (entry, ProviderClient(provider: entry.provider, key: key))
        }
        let report = try await URL.withTemporaryFolder { folder in
            try await OutsideCheck(
                datasets: Datasets(), models: try await Parity(resources: resources, compiledIn: folder).models,
                foodDatabase: try FoodDatabase.load(Data(contentsOf: resources.appending(path: "FoodDatabase.json"))), remote: remote
            ).report()
        }
        try shared.publish(report)
    }
}

struct OutsideCheck {
    static let dataset = "vlm_food_benchmark"

    enum Skip: String, CaseIterable {
        case noPhoto = "photo not found or unreadable"
        /// An error, or a refusal the phone sends nothing after.
        case nothingToSend = "nothing to send"
    }

    /// `mapping.json`, as `Tools/datasets/mapping.py` reads it: a food it leaves out is of no food of the list.
    private struct Mapping: Decodable {
        var foodListVersion: String
        var map: [String: String]

        enum CodingKeys: String, CodingKey {
            case foodListVersion = "food_list_version"
            case map
        }
    }

    private struct Share {
        var foods = 0
        var named = 0

        var cells: [Cell] { [.integer(foods), .integer(named), .optional(foods == 0 ? nil : Double(named) / Double(foods))] }
    }

    var datasets: Datasets
    /// The build's models.
    var models: GivenModels
    var foodDatabase: FoodDatabase
    var remote: (model: RemoteModel, client: any RemoteEstimating)?

    func report() async throws -> Report {
        let id = Self.dataset
        let description = try datasets.describe(id)
        guard let labels = description.files.first(where: { $0.path.hasSuffix(".csv") }), let photos = description.files.first(where: { $0.path.hasSuffix("/") }) else {
            throw Refusal("\(id): its description names no labels and no folder of photos")
        }
        let columns = ["dataset", "status", "photos", "weighed_foods", "of_the_food_list"]
        // A dataset that is not on this Mac is said to be absent, and stops nothing else (2.8).
        guard let file = try? Data(contentsOf: datasets.data.appending(path: labels.path)), datasets.data.appending(path: photos.path).isThere else {
            return Report(tables: [Table(title: "dataset", columns: columns, rows: [[.text(id), "absent", .absent, .absent, .absent]])])
        }
        guard file.sha256 == labels.sha256 else { throw Refusal("\(id): checksum mismatch: \(labels.path)") }
        let mapping = try JSONDecoder().decode(Mapping.self, from: Data(contentsOf: datasets.descriptions.appending(path: "\(id)/mapping.json")))
        guard mapping.foodListVersion == FoodList.version else {
            throw Refusal("\(id): its mapping was made for food list \(mapping.foodListVersion), not \(FoodList.version)")
        }
        guard let segmenter = models.segmenter else { throw Refusal("the build has no segmenter to find the food with") }
        let estimator = Estimator(models: BuildModels(given: models), foodDatabase: foodDatabase, order: .default)

        let frame = try DataFrame(csvData: file, types: ["image": .string, "food": .string, "portion": .double])
        var weighed: [String: [(food: String, grams: Double)]] = [:]
        for row in frame.rows {
            guard let image = row["image"] as? String, let food = row["food"] as? String, let grams = row["portion"] as? Double else { continue }
            weighed[image, default: []].append((food, grams))
        }

        var skipped = SkipTally<Skip>()
        var (found, named) = (Share(), Share())
        var (answers, invalid, errors): (Int, Int, [Double]) = (0, 0, [])
        for image in weighed.keys.sorted() {
            // The weighed grams of each food of the food list on the photo.
            var listed: [String: Double] = [:]
            for (food, grams) in weighed[image] ?? [] {
                if let key = mapping.map[food] { listed[key, default: 0] += grams }
            }
            let mapped = (weighed[image] ?? []).compactMap { mapping.map[$0.food] }
            guard let photo = try? Data(contentsOf: datasets.data.appending(path: photos.path).appending(path: image)),
                  let size = try? PhotoDecoder.decode(photo).size
            else {
                skipped.add(.noPhoto)
                continue
            }
            let made = await estimator.run(Self.input(photo, size))
            let seen = Set(made.modelOutputs?.foods.foods.compactMap(\.key) ?? [])
            found.foods += mapped.count
            found.named += mapped.count(where: seen.contains)

            guard let remote else { continue }
            let settings = RemoteSettings(isOn: true, model: remote.model, hasKey: true, timeout: RemoteScore.timeout)
            guard made.outcome.isSent,
                  let result = await RemoteRunner(client: remote.client).run(made, settings: settings, database: foodDatabase)
            else {
                skipped.add(.nothingToSend)
                continue
            }
            answers += 1
            guard let answer = result.answer else {
                invalid += 1
                continue
            }
            var grams: [String: Double] = [:]
            for food in answer.foods + answer.added {
                if let closest = food.closest { grams[closest, default: 0] += food.grams }
            }
            named.foods += mapped.count
            named.named += mapped.count { grams[$0] != nil }
            errors += listed.keys.sorted().compactMap { key in grams[key].map { abs($0 - (listed[key] ?? 0)) } }
        }

        var tables = [
            Table(title: "dataset", columns: columns, rows: [[
                .text(id), "read", .integer(weighed.count), .integer(frame.rows.count),
                .integer(weighed.values.joined().count { mapping.map[$0.food] != nil }),
            ]]),
            Table(title: "segmenter", columns: ["version", "foods", "named", "share"], rows: [[.text(segmenter.identity.version)] + found.cells]),
        ]
        if let remote {
            tables.append(Table(
                title: "remote", columns: ["model", "answers", "invalid", "foods", "named", "share", "weighed", "mean_absolute_error_grams"],
                rows: [[.text(remote.model.modelIdentifier), .integer(answers), .integer(invalid)] + named.cells + [.integer(errors.count), .optional(errors.mean)]]
            ))
        }
        return Report(tables: tables, skipped: skipped)
    }

    /// A photo as a capture of one photo with no depth. The dataset gives no lens, so it is one whose
    /// focal length is the photo's width; nothing here is measured with it.
    private static func input(_ photo: Data, _ size: PixelSize) -> CaptureInput {
        let lens = LensParameters(fx: Double(size.width), fy: Double(size.width), cx: Double(size.width) / 2, cy: Double(size.height) / 2, size: size)
        let top = CapturedFrame(
            role: .topDown, takenAt: Date(timeIntervalSince1970: 0), photo: photo, size: size, lens: lens,
            pose: CameraPose(worldFromCamera: .rotation(about: Vector3(1, 0, 0), degrees: 90)), depth: nil, sessionGeneration: 0,
            displayOrientation: .up
        )
        return CaptureInput(
            attempt: UUID(), path: .oneView, top: top, oblique: nil, card: nil,
            settings: CaptureSettings(path: .oneView, hasDepthSensor: false, obliqueTiltUnlocked: false, estimateOrder: nil)
        )
    }
}
