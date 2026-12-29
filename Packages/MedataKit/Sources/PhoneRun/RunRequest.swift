import CoreML
import Estimation
import Foundation

/// The compute units a model runs on, by the names the Mac's commands take.
public enum Units: String, Codable, Sendable, CaseIterable {
    case app, cpu
    case neuralEngine = "neural-engine"
    case gpu, all

    /// Nothing for `app`: each model then has the units the app runs it on.
    public var coreML: MLComputeUnits? {
        switch self {
        case .app: nil
        case .cpu: .cpuOnly
        case .neuralEngine: .cpuAndNeuralEngine
        case .gpu: .cpuAndGPU
        case .all: .all
        }
    }

    public init(_ units: MLComputeUnits) {
        self = Self.allCases.first { $0.coreML == units } ?? .all
    }
}

/// One model to run on one capture (training design, Phone runner): the content of `request.json`.
public struct RunRequest: Codable, Sendable, Equatable {
    public var run: UUID
    public var role: ModelRole
    /// The compiled model's name in the runner's folder.
    public var model: String
    public var units: Units
    public var predictions: Int
    public var limitSeconds: Int

    public init(run: UUID, role: ModelRole, model: String, units: Units, predictions: Int, limitSeconds: Int) {
        self.run = run
        self.role = role
        self.model = model
        self.units = units
        self.predictions = predictions
        self.limitSeconds = limitSeconds
    }
}

/// The files of a run, in a folder of its own named by its identity, beside the models.
public enum RunFile {
    public static let request = "request.json"
    public static let capture = "capture.medatabundle"
    public static let lines = "lines.jsonl"
    public static let output = "output.tensors"
}

/// The runner and the phone it is on, as the first line of a run says.
public struct Runner: Codable, Sendable, Equatable {
    public var stamp: String
    /// Whether it was built with the larger memory limit iOS offers.
    public var hasLargerLimit: Bool
    /// The version of iOS, and the phone as Apple numbers its models (`iPhone17,1`).
    public var system: String
    public var phone: String

    public init(stamp: String, hasLargerLimit: Bool, system: String, phone: String) {
        self.stamp = stamp
        self.hasLargerLimit = hasLargerLimit
        self.system = system
        self.phone = phone
    }
}

/// What a run records as it happens: one line of `lines.jsonl`. A stage
/// has a line as it begins, so the last line is what was under way when a run was ended.
public struct RunLine: Codable, Sendable, Equatable {
    public enum Stage: RawRepresentable, Codable, Sendable, Equatable {
        /// The capture is being read.
        case started
        case loading, loaded
        /// The number of the prediction, from 1.
        case predicting(Int), predicted(Int)
        /// The output is being written.
        case saving
        case done, failed, limit

        private static let plain: [Stage] = [.started, .loading, .loaded, .saving, .done, .failed, .limit]

        public init?(rawValue: String) {
            let words = rawValue.split(separator: " ")
            if let stage = Self.plain.first(where: { $0.rawValue == rawValue }) {
                self = stage
            } else if words.count == 2, let number = Int(words[1]), words[0] == "predicting" || words[0] == "predicted" {
                self = words[0] == "predicted" ? .predicted(number) : .predicting(number)
            } else {
                return nil
            }
        }

        public var rawValue: String {
            switch self {
            case .started: "started"
            case .loading: "loading"
            case .loaded: "loaded"
            case .predicting(let number): "predicting \(number)"
            case .predicted(let number): "predicted \(number)"
            case .saving: "saving"
            case .done: "done"
            case .failed: "failed"
            case .limit: "limit"
            }
        }

        /// Whether a run has ended with it.
        public var isEnd: Bool { [.done, .failed, .limit].contains(self) }
    }

    public var stage: Stage
    /// The load's, or the prediction's.
    public var milliseconds: Int?
    /// The memory left to the process now, and the least it has had, in bytes. A Mac gives neither.
    public var available: Int?
    public var leastAvailable: Int?
    /// The most memory the process has held, in bytes.
    public var peakFootprint: Int?
    /// How hot the phone is: `nominal`, `fair`, `serious` or `critical`.
    public var thermalState: String?
    public var error: String?
    /// In the line `started`.
    public var runner: Runner?
    /// In the line `loaded`: whether the runner had not loaded this model on these units before.
    public var isFirstLoad: Bool?

    public init(stage: Stage) {
        self.stage = stage
    }

    /// The lines of a results file. One cut short, as the last may be, is left out.
    public static func lines(_ file: Data) -> [RunLine] {
        file.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONDecoder().decode(RunLine.self, from: $0) }
    }
}
