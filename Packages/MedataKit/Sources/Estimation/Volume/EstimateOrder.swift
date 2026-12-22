import Foundation
import Platform

// The estimate order (4.17 to 4.19, 4.22; estimation design, The estimate order and the chosen
// method). `estimate-order.json` is written by training's bundling command and has no writer in
// the app. No precedence between methods is written in code: the order says which comes first.

/// Each capture path's estimate order, as the build ships it.
public struct EstimateOrder: Sendable, Codable, Equatable {
    public var version: String
    public var paths: [CapturePath: PathOrder]

    public init(version: String, paths: [CapturePath: PathOrder]) {
        self.version = version
        self.paths = paths
    }
}

extension CapturePath: CodingKeyRepresentable {}

extension EstimateOrder {
    /// The methods of the method table (4.10), in its order.
    public static let tableMethods: [MethodName] = [.depth, .fused, .scaled, .card, .stereo, .own]

    /// The order for every path whose order the build does not ship (4.18, Q41).
    public static let `default` = EstimateOrder(version: "default", paths: [:])

    /// The build's `estimate-order.json`, decoded once at launch. A build without the file, or with
    /// one that does not decode, uses the default order for every path; either is logged here, once.
    public static func load(_ data: Data?, log: Log) -> EstimateOrder {
        guard let data else {
            log.info("order.default", .code("absent"))
            return .default
        }
        do {
            return try JSONDecoder().decode(EstimateOrder.self, from: data)
        } catch {
            log.error("order.default", .code("undecodable"))
            return .default
        }
    }

    /// The order a capture on `path` uses. While the user has set an order it is theirs, for both
    /// paths: their methods in their sequence, then each of the build's `methods` they lack, with no
    /// blend and no remote entry (13.12). Otherwise the path's order from the file, or the default.
    /// Bounds are always the file's for the path.
    public func order(for path: CapturePath, userOrder: [MethodName]?, methods: [MethodName]) -> PathOrder {
        let shipped = paths[path]
        guard let userOrder else { return shipped ?? .default }
        var names: [MethodName] = []
        for name in userOrder + methods where !names.contains(name) {
            names.append(name)
        }
        return PathOrder(entries: names.map(OrderEntry.method), bounds: shipped?.bounds ?? [:], setByUser: true)
    }

    /// The build's `methods` as Settings › Capture lists them (13.12): in the order a capture on
    /// `path` uses, with blends and remote entries left out, then each method that order lacks.
    public func methods(for path: CapturePath, userOrder: [MethodName]?, methods: [MethodName]) -> [MethodName] {
        var names: [MethodName] = []
        for case .method(let name) in order(for: path, userOrder: userOrder, methods: methods).entries
        where methods.contains(name) && !names.contains(name) {
            names.append(name)
        }
        return names + methods.filter { !names.contains($0) }
    }
}

/// One path's order: its entries, first to last, and the measured bound of each entry that has one
/// (training 16.15).
public struct PathOrder: Sendable, Codable, Equatable {
    public var entries: [OrderEntry]
    /// By `OrderEntry.key`.
    public var bounds: [String: Double]
    /// The order is the user's own (13.12).
    public var setByUser: Bool

    public init(entries: [OrderEntry], bounds: [String: Double], setByUser: Bool) {
        self.entries = entries
        self.bounds = bounds
        self.setByUser = setByUser
    }

    private enum CodingKeys: String, CodingKey {
        case entries, bounds, setByUser
    }

    /// The default order: each method of the table in its order, no blend, no remote entry, no bound.
    public static let `default` = PathOrder(entries: EstimateOrder.tableMethods.map(OrderEntry.method), bounds: [:], setByUser: false)

    /// The first method or blend entry that may be chosen for a capture whose worked-out methods are
    /// `methods`, or nil with none (4.17). Remote entries are passed over, and a method not in the
    /// order is never chosen. A blend may be chosen when every method it names was worked out.
    public func chosen(from methods: [MethodVolumes]) -> OrderEntry? {
        entries.first { entry in
            switch entry {
            case .method(let name): methods.contains { $0.method == name && $0.mayBeChosen }
            case .blend(_, let weights): weights.allSatisfy { weight in methods.contains { $0.method == weight.method } }
            case .remote: false
            }
        }
    }

    /// The blend entry of that name, where the order has one.
    public func blend(_ name: MethodName) -> [BlendWeight]? {
        for case .blend(name, let weights) in entries { return weights }
        return nil
    }

    /// The build's file holds no `setByUser`; an order read from it is the build's.
    public init(from decoder: Decoder) throws {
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

/// One method of a blend and its weight.
public struct BlendWeight: Sendable, Codable, Equatable {
    public var method: MethodName
    public var weight: Double

    public init(method: MethodName, weight: Double) {
        self.method = method
        self.weight = weight
    }
}

/// An entry of an order: a method, a blend of methods (4.22), or one way of one remote model (12.12).
public enum OrderEntry: Sendable, Equatable {
    case method(MethodName)
    /// The weights in the order the blend's name gives its methods (`depth+fused`).
    case blend(MethodName, weights: [BlendWeight])
    case remote(modelIdentifier: String, way: RemoteWay)

    /// The entry's key in `PathOrder.bounds`: a method's or blend's name, or `remote:<model>:<way>`.
    public var key: String {
        switch self {
        case .method(let name), .blend(let name, _): name.rawValue
        case .remote(let model, let way): "remote:\(model):\(way.rawValue)"
        }
    }
}

extension OrderEntry: Codable {
    private enum CodingKeys: String, CodingKey {
        case method, blend, weights, remote, way
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let method = try container.decodeIfPresent(MethodName.self, forKey: .method) {
            self = .method(method)
        } else if let blend = try container.decodeIfPresent(MethodName.self, forKey: .blend) {
            let weights = try container.decode([String: Double].self, forKey: .weights)
            let named = blend.rawValue.split(separator: "+").map(String.init)
            // The name's order first, then any method it does not name, by name.
            let order = weights.keys.sorted { a, b in
                let (ia, ib) = (named.firstIndex(of: a) ?? named.count, named.firstIndex(of: b) ?? named.count)
                return ia != ib ? ia < ib : a < b
            }
            self = .blend(blend, weights: order.map { BlendWeight(method: MethodName($0), weight: weights[$0]!) })
        } else if let model = try container.decodeIfPresent(String.self, forKey: .remote) {
            self = .remote(modelIdentifier: model, way: try container.decode(RemoteWay.self, forKey: .way))
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "An entry is a method, a blend or a remote model"
            ))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .method(let name):
            try container.encode(name, forKey: .method)
        case .blend(let name, let weights):
            try container.encode(name, forKey: .blend)
            try container.encode(
                Dictionary(weights.map { ($0.method.rawValue, $0.weight) }) { first, _ in first }, forKey: .weights
            )
        case .remote(let model, let way):
            try container.encode(model, forKey: .remote)
            try container.encode(way, forKey: .way)
        }
    }
}
