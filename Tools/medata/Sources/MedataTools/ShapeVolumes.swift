import ArgumentParser
import Estimation
import Foundation
import RemoteEstimation

/// `medata shape-volumes`: the food volume of each depth image a shape model gave, and of the
/// measured one it stands against, by the estimator's `HeightGrid` (16.3, 16.4). No Python code
/// works out a volume.
struct ShapeVolumes: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "shape-volumes", abstract: "Measures the food volume of each depth image with the estimator's code."
    )

    enum Skip: String, CaseIterable {
        case noTarget = "no target"
        case predictionUnreadable = "prediction cannot be read"
        case targetUnreadable = "target cannot be read"
        case noFood = "no food in the target"
    }

    @Option(help: "The folder of the model's depth images, one <image>.tensors each.")
    var predictions: URL

    @Option(help: "The folder of their shape targets, under the same names.")
    var targets: URL

    @OptionGroup var shared: SharedOptions

    func run() throws {
        var rows: [[Cell]] = []
        var skips = SkipTally<Skip>()
        let files = try FileManager.default.contentsOfDirectory(at: predictions, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tensors" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            let targetFile = targets.appending(path: file.lastPathComponent)
            guard FileManager.default.fileExists(atPath: targetFile.path(percentEncoded: false)) else {
                skips.add(.noTarget)
                continue
            }
            guard let target = (try? TensorFile(Data(contentsOf: targetFile))).flatMap(ShapeTarget.init) else {
                skips.add(.targetUnreadable)
                continue
            }
            guard let depth = (try? TensorFile(Data(contentsOf: file))).flatMap({ DepthImage($0, view: target.depth.lens) }) else {
                skips.add(.predictionUnreadable)
                continue
            }
            guard !target.foods.isEmpty else {
                skips.add(.noFood)
                continue
            }
            let (predicted, measured) = (target.volumes(of: depth), target.volumes(of: target.depth))
            for food in target.foods {
                rows.append([
                    .text(file.deletingPathExtension().lastPathComponent), .text(FoodList.channelNames[food]),
                    .number(predicted[food] ?? 0), .number(measured[food] ?? 0),
                ])
            }
        }
        let columns = ["image", "food", "volume_cm3", "target_volume_cm3"]
        try shared.publish(Report(tables: [Table(title: "volumes", columns: columns, rows: rows)], skipped: skips))
    }
}

/// What a depth image is measured with: the measured shape of one top-down photo's food
/// (training design, Shape target).
struct ShapeTarget {
    /// The measured depth, with nothing where there is no reading.
    var depth: DepthImage
    var mask: FoodMask
    var plane: Plane

    /// Nothing where a tensor is missing or of another shape, or where the plane does not face the lens.
    init?(_ file: TensorFile) {
        guard let lens = Self.four("lens", in: file), lens[0] > 0, lens[1] > 0,
              let plane = Self.four("plane", in: file), plane[2] < 0,
              let shape = file.tensor("depth")?.shape, shape.count == 2,
              let readings = file.tensor("readings"), readings.type == .uint8, readings.shape == shape,
              let food = file.tensor("food"), food.type == .uint8, food.shape.count == 2
        else { return nil }
        let view = LensParameters(fx: lens[0], fy: lens[1], cx: lens[2], cy: lens[3], size: PixelSize(width: shape[1], height: shape[0]))
        guard let depth = DepthImage(file, view: view, readings: [UInt8](readings.bytes)) else { return nil }
        self.depth = depth
        let size = PixelSize(width: food.shape[1], height: food.shape[0])
        mask = FoodMask(size: size, photo: size, classes: [UInt8](food.bytes))
        self.plane = Plane(normal: Vector3(plane[0], plane[1], plane[2]), offset: plane[3] * 1000)
    }

    private static func four(_ name: String, in file: TensorFile) -> [Double]? {
        guard let tensor = file.tensor(name), tensor.shape == [4], let values = tensor.floats, values.allSatisfy(\.isFinite) else { return nil }
        return values.map(Double.init)
    }

    /// The mask's foods and `Unknown food`, by class.
    var foods: [Int] {
        Set(mask.indices).map(Int.init).filter(FoodList.isFoodArea).sorted()
    }

    /// Each food's volume in cm³ as a depth image of the same view shows it above the target's plane.
    func volumes(of depth: DepthImage) -> [Int: Double] {
        HeightGrid.build(depth: depth, plane: plane, mask: mask).volumes()
    }
}

extension DepthImage {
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
