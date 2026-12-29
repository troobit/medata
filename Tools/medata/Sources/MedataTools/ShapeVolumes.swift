import ArgumentParser
import Estimation
import Foundation
import RemoteEstimation
import Training

/// `medata shape-volumes`: the food volume of each depth image a shape model gave, and of the
/// measured one it stands against, by the estimator's own code (16.3, 16.4). No Python code works
/// out a volume.
struct ShapeVolumes: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shape-volumes", abstract: "Measures the food volume of each depth image with the estimator's code."
    )

    enum Skip: String, CaseIterable, Error {
        case noTarget = "no target"
        case predictionUnreadable = "prediction cannot be read"
        case targetUnreadable = "target cannot be read"
        case noFood = "no food in the target"
        case noSurface = "no resting surface in the target"
        case predictionUnmeasured = "no food or resting surface in the prediction"
        case checkpointUnmeasured = "checkpoint's image cannot be measured"
    }

    @Option(help: "The folder of the model's depth images, one <image>.tensors each.")
    var predictions: URL

    @Option(help: "The folder of their shape targets, under the same names.")
    var targets: URL

    @Option(help: "The folder of the checkpoint's depth images, to compare an exported model's with.")
    var checkpoint: URL?

    @OptionGroup var shared: SharedOptions

    func run() throws {
        var rows: [[Cell]] = []
        var agreement: [[Cell]] = []
        var skips = SkipTally<Skip>()
        let files = try FileManager.default.contentsOfDirectory(at: predictions, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tensors" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            let image = file.deletingPathExtension().lastPathComponent
            let (target, volumes): (ShapeTarget, ShapeTarget.Volumes)
            do throws(Skip) {
                (target, volumes) = try measure(file)
            } catch {
                skips.add(error)
                continue
            }
            for food in target.foods {
                rows.append([
                    .text(image), .text(FoodList.channelNames[food]), .number(volumes.own[food] ?? 0),
                    .number(volumes.trueScale[food] ?? 0), .number(target.volumes[food] ?? 0),
                ])
            }
            guard let checkpoint else { continue }
            guard let original = DepthImage(contentsOf: checkpoint.appending(path: file.lastPathComponent), view: target.depth.lens),
                  let volume = target.volumes(of: original)?.own.values.reduce(0, +)
            else {
                skips.add(.checkpointUnmeasured)
                continue
            }
            let exported = volumes.own.values.reduce(0, +)
            agreement.append([
                .text(image), .number(exported), .number(volume), .text(Self.agrees(exported, withCheckpoint: volume) ? "yes" : "no"),
            ])
        }
        let columns = ["image", "food", "volume_cm3", "true_scale_volume_cm3", "target_volume_cm3"]
        var tables = [Table(title: "volumes", columns: columns, rows: rows)]
        if checkpoint != nil {
            tables.append(Table(title: "agreement", columns: ["image", "volume_cm3", "checkpoint_volume_cm3", "agrees"], rows: agreement))
        }
        try shared.publish(Report(tables: tables, skipped: skips))
    }

    /// 16.3: within 2 % of the checkpoint's volume. One that rounds to 0 cm³ shows no food, and nothing agrees with it.
    static func agrees(_ volume: Double, withCheckpoint checkpoint: Double) -> Bool {
        checkpoint.rounded() > 0 && abs(volume - checkpoint) <= 0.02 * checkpoint
    }

    /// A prediction's target and its volumes.
    private func measure(_ file: URL) throws(Skip) -> (ShapeTarget, ShapeTarget.Volumes) {
        let targetFile = targets.appending(path: file.lastPathComponent)
        guard FileManager.default.fileExists(atPath: targetFile.path(percentEncoded: false)) else { throw .noTarget }
        guard let content = try? TensorFile(Data(contentsOf: targetFile)) else { throw .targetUnreadable }
        let target = try ShapeTarget(content)
        guard let prediction = DepthImage(contentsOf: file, view: target.depth.lens) else { throw .predictionUnreadable }
        guard let volumes = target.volumes(of: prediction) else { throw .predictionUnmeasured }
        return (target, volumes)
    }
}

/// What a depth image is measured with: the measured shape of one top-down photo's food
/// (training design, Shape target).
struct ShapeTarget {
    /// Each food's volume in cm³, by its class. A food that stands no higher than the surface is left out.
    struct Volumes {
        /// At the image's own scale: the phone's method `own`, and `fused` for depth completion.
        var own: [Int: Double]
        /// With its distances multiplied by the factor that gives them the target's scale: the phone's method `scaled`.
        var trueScale: [Int: Double]
    }

    /// The measured depth. Only its readings have the highest confidence.
    var depth: DepthMap
    var mask: FoodMask
    /// The pixels round the food that show what it rests on, by the phone's own rule. Every image
    /// of the view has its plane fitted through its own distances there.
    var surface: RestingSurface
    /// The measured depth's own volumes.
    var volumes: [Int: Double]

    /// The skip is what the target lacks: a tensor, any food, or a surface round it.
    init(_ file: TensorFile) throws(ShapeVolumes.Skip) {
        guard let lens = Self.lens(in: file), let shape = file.tensor("depth")?.shape, shape.count == 2,
              let readings = file.tensor("readings"), readings.type == .uint8, readings.shape == shape,
              let food = file.tensor("food"), food.type == .uint8, food.shape.count == 2
        else { throw .targetUnreadable }
        let view = LensParameters(fx: lens[0], fy: lens[1], cx: lens[2], cy: lens[3], size: PixelSize(width: shape[1], height: shape[0]))
        guard let image = DepthImage(file, view: view, readings: [UInt8](readings.bytes)) else { throw .targetUnreadable }
        let depth = DepthMap(
            size: view.size, lens: view, millimetres: image.distances, confidence: readings.bytes.map { $0 == 0 ? 0 : DepthMap.highestConfidence }
        )
        let size = PixelSize(width: food.shape[1], height: food.shape[0])
        try self.init(depth: depth, mask: FoodMask(size: size, photo: size, classes: [UInt8](food.bytes)))
    }

    /// From a capture's depth and the foods found in its photo.
    init(depth: DepthMap, mask: FoodMask) throws(ShapeVolumes.Skip) {
        self.depth = depth
        self.mask = mask
        let readings = zip(depth.distances, depth.confidences).map { $1 == DepthMap.highestConfidence ? $0 : .nan }
        let image = DepthImage(size: depth.size, lens: depth.lens, millimetres: readings)
        guard mask.indices.contains(where: { FoodList.isFoodArea(Int($0)) }) else { throw .noFood }
        guard let surface = RestingSurface.find(mask: mask, lens: depth.lens, in: .depth(depth)), let plane = surface.plane(through: image) else {
            throw .noSurface
        }
        self.surface = surface
        volumes = HeightGrid.build(depth: image, plane: plane, mask: mask).volumes()
    }

    private static func lens(in file: TensorFile) -> [Double]? {
        guard let tensor = file.tensor("lens"), tensor.shape == [4], let values = tensor.floats, values.allSatisfy(\.isFinite),
              values[0] > 0, values[1] > 0
        else { return nil }
        return values.map(Double.init)
    }

    /// The mask's foods and `Unknown food`, by class.
    var foods: [Int] {
        Set(mask.indices).map(Int.init).filter(FoodList.isFoodArea).sorted()
    }

    /// A depth image of the same view measured from the plane it shows at the surface's pixels.
    /// Nothing where it has too few distances there, or none at the food.
    func volumes(of image: DepthImage) -> Volumes? {
        guard let plane = surface.plane(through: image),
              let factor = StandardVolume.scaledFactor(depth: depth, reconstruction: image, mask: mask)
        else { return nil }
        return Volumes(
            own: HeightGrid.build(depth: image, plane: plane, mask: mask).volumes(),
            trueScale: HeightGrid.build(depth: image, scale: factor, plane: plane.scaled(by: factor), mask: mask).volumes()
        )
    }
}

extension DepthImage {
    /// A prediction's file. Nothing where it is not there or is of another form.
    init?(contentsOf file: URL, view: LensParameters) {
        guard let content = try? TensorFile(Data(contentsOf: file)) else { return nil }
        self.init(content, view: view)
    }

    /// A file's `depth` tensor: metres along the lens's axis at any size, for the view `view` is
    /// the lens of. Nothing where `readings` is 0 or the value is not a distance.
    init?(_ file: TensorFile, view: LensParameters, readings: [UInt8]? = nil) {
        guard let tensor = file.tensor("depth"), tensor.shape.count == 2, let metres = tensor.floats else { return nil }
        let size = PixelSize(width: tensor.shape[1], height: tensor.shape[0])
        let millimetres = metres.enumerated().map { pixel, value in
            value.isFinite && value > 0 && readings?[pixel] != 0 ? value * 1000 : .nan
        }
        self.init(size: size, lens: view.scaled(to: size), millimetres: millimetres)
    }
}
