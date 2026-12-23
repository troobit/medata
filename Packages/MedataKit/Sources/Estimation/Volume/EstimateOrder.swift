import Foundation
import Platform

/// The estimate order a build ships (4.18): for each capture path, the methods, blends and remote
/// entries placed by their measured error. Training's bundling command writes
/// `estimate-order.json`; nothing in the app writes it (4.19).
public struct EstimateOrder: Sendable, Codable, Equatable {
    public var version: String
    public var paths: [CapturePath: PathOrder]

    public init(version: String, paths: [CapturePath: PathOrder]) {
        self.version = version
        self.paths = paths
    }

    /// The methods of the table in section 4, in the default order.
    public static let defaultMethods: [MethodName] = [.depth, .fused, .scaled, .card, .stereo, .own]

    /// The order of a build that ships none: every path takes the default.
    public static let `default` = EstimateOrder(version: "default", paths: [:])

    /// The build's file, decoded once at launch. A build without the file, or with one that does
    /// not decode, uses the default order for every path, and says so in the log once.
    public static func bundled(_ file: Data?, log: Log = Log(category: "Capture")) -> EstimateOrder {
        guard let file else {
            log.info("order.default", .code("absent"))
            return .default
        }
        do {
            return try JSONDecoder().decode(EstimateOrder.self, from: file)
        } catch {
            log.error("order.default", .code("undecodable"))
            return .default
        }
    }

    /// The order for one capture. The user's order, where set, replaces the build's for both
    /// paths: its methods in the user's sequence, then any method the build carries that it
    /// lacks, with no blend and no remote entry. Bounds are still the build's (13.12).
    public func path(_ path: CapturePath, userOrder: [MethodName]? = nil, carried: [MethodName] = defaultMethods) -> PathOrder {
        let shipped = paths[path] ?? .default
        guard let userOrder else { return shipped }
        let methods = userOrder + carried.filter { !userOrder.contains($0) }
        return PathOrder(entries: methods.map(OrderEntry.method), bounds: shipped.bounds, setByUser: true)
    }

    enum CodingKeys: String, CodingKey {
        case version, paths
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(String.self, forKey: .version)
        // A path this build does not know is left out; it has no capture to order.
        let byName = try container.decode([String: PathOrder].self, forKey: .paths)
        paths = Dictionary(uniqueKeysWithValues: byName.compactMap { name, order in CapturePath(rawValue: name).map { ($0, order) } })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(Dictionary(uniqueKeysWithValues: paths.map { ($0.key.rawValue, $0.value) }), forKey: .paths)
    }
}

/// One path's order as a capture reads it, which is also what the meal records (8.2).
public struct PathOrder: Sendable, Codable, Equatable {
    public var entries: [OrderEntry]
    /// The measured bound by entry (training 16.15).
    public var bounds: [String: Double]
    public var setByUser: Bool

    public init(entries: [OrderEntry], bounds: [String: Double] = [:], setByUser: Bool = false) {
        self.entries = entries
        self.bounds = bounds
        self.setByUser = setByUser
    }

    /// `depth`, `fused`, `scaled`, `card`, `stereo`, `own`; no blend, no remote entry, no bound.
    public static let `default` = PathOrder(entries: EstimateOrder.defaultMethods.map(OrderEntry.method))

    /// The first method or blend of the order that may be chosen, given the methods worked out
    /// (4.17). Remote entries are passed over, and a method outside the order is never chosen.
    public func chosen(among workedOut: [MethodVolumes]) -> OrderEntry? {
        entries.first { mayBeChosen($0, among: workedOut) }
    }

    /// Every method worked out that may be chosen, then every blend of the order that may be,
    /// whatever place the order gives them (training 14.3).
    public func choosable(among workedOut: [MethodVolumes]) -> [MethodName] {
        workedOut.filter(\.mayBeChosen).map(\.method) + entries.compactMap { entry in
            if case .blend(let name, _) = entry, mayBeChosen(entry, among: workedOut) { name } else { nil }
        }
    }

    private func mayBeChosen(_ entry: OrderEntry, among workedOut: [MethodVolumes]) -> Bool {
        switch entry {
        case .method(let name): workedOut.contains { $0.method == name && $0.mayBeChosen }
        // A blend needs every method it names to have been worked out (4.22).
        case .blend(_, let weights): !weights.isEmpty && weights.keys.allSatisfy { name in workedOut.contains { $0.method == name } }
        case .remote: false
        }
    }

    /// The measured bound the build ships for an entry, where it ships one (6.3).
    public func bound(for entry: OrderEntry) -> Double? {
        bounds[entry.boundKey]
    }

    /// The bound for the chosen method or blend, by its name.
    public func bound(forChosen name: MethodName) -> Double? {
        bounds[name.rawValue]
    }

    /// The weights of the blend an entry of this order names.
    public func weights(ofBlend name: MethodName) -> [MethodName: Double]? {
        for case .blend(name, let weights) in entries { return weights }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case entries, bounds, setByUser
    }

    /// The build's file gives `bounds` only where it has some, and never `setByUser`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decode([OrderEntry].self, forKey: .entries)
        bounds = try container.decodeIfPresent([String: Double].self, forKey: .bounds) ?? [:]
        setByUser = try container.decodeIfPresent(Bool.self, forKey: .setByUser) ?? false
    }
}

/// How a remote answer is applied (12.12).
public enum RemoteWay: String, Sendable, Codable {
    case whole, named
}

/// One place in an estimate order.
public enum OrderEntry: Sendable, Codable, Equatable {
    case method(MethodName)
    /// A named weighted mean of methods (4.22).
    case blend(MethodName, weights: [MethodName: Double])
    /// A remote model, by its identifier, and the way its answer is applied.
    case remote(String, way: RemoteWay)

    /// The method's or the blend's name; nothing for a remote entry.
    public var name: MethodName? {
        switch self {
        case .method(let name), .blend(let name, _): name
        case .remote: nil
        }
    }

    /// The key of the entry's bound in the build's file: a method's or blend's name, or
    /// `remote:<model identifier>:<way>`.
    public var boundKey: String {
        switch self {
        case .method(let name), .blend(let name, _): name.rawValue
        case .remote(let model, let way): "remote:\(model):\(way.rawValue)"
        }
    }

    enum CodingKeys: String, CodingKey {
        case method, blend, weights, remote, way
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let name = try container.decodeIfPresent(String.self, forKey: .method) {
            self = .method(MethodName(name))
        } else if let name = try container.decodeIfPresent(String.self, forKey: .blend) {
            let weights = try container.decode([String: Double].self, forKey: .weights)
            self = .blend(MethodName(name), weights: Dictionary(uniqueKeysWithValues: weights.map { (MethodName($0.key), $0.value) }))
        } else {
            self = .remote(try container.decode(String.self, forKey: .remote), way: try container.decode(RemoteWay.self, forKey: .way))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .method(let name):
            try container.encode(name.rawValue, forKey: .method)
        case .blend(let name, let weights):
            try container.encode(name.rawValue, forKey: .blend)
            try container.encode(Dictionary(uniqueKeysWithValues: weights.map { ($0.key.rawValue, $0.value) }), forKey: .weights)
        case .remote(let model, let way):
            try container.encode(model, forKey: .remote)
            try container.encode(way, forKey: .way)
        }
    }
}

extension MethodName {
    public static let depth = MethodName("depth")
    public static let fused = MethodName("fused")
    public static let scaled = MethodName("scaled")
    public static let card = MethodName("card")
    public static let stereo = MethodName("stereo")
    public static let own = MethodName("own")
}
