import AppleArchive
import CryptoKit
import Estimation
import Foundation
import Synchronization
import System

/// One attempt's capture bundle (training design, Capture bundle): an Apple Archive, compressed
/// with LZFSE, of everything the estimator received and what each model gave, so that a replay
/// needs no other file (11.2). Its first entry is the manifest, which lists every other in order.
public struct CaptureBundle: Sendable {
    public struct Manifest: Sendable, Codable, Equatable {
        public struct Entry: Sendable, Codable, Equatable {
            public var name: String
            public var bytes: Int
            public var sha256: String
        }

        public var format = Self.format
        /// The identity of its meal too, where one was recorded (11.3).
        public var attempt: UUID
        /// When the top-down photo was taken.
        public var time: Date
        public var buildStamp: String
        public var models: [RecordedModel]
        public var foodListVersion: String
        public var foodDatabaseEdition: String
        public var path: CapturePath
        public var result: AttemptResult
        public var entries: [Entry]

        static let format = 1
        static let name = "manifest.json"
    }

    /// The archive does not hold what its manifest lists.
    public struct Malformed: Error {}

    public var manifest: Manifest
    public var input: CaptureInput
    /// Nothing where a model stage failed or the attempt was interrupted.
    public var modelOutputs: ModelOutputs?
    public var outcome: EstimateOutcome
    /// The food database's file, as it was.
    public var foodDatabase: Data
    public var order: EstimateOrder

    /// The build's data the attempt was made with.
    public var context: AttemptContext {
        AttemptContext(
            foodDatabase: foodDatabase, foodDatabaseEdition: manifest.foodDatabaseEdition, order: order,
            foodListVersion: manifest.foodListVersion, buildStamp: manifest.buildStamp
        )
    }
}

// MARK: Writing

extension CaptureBundle {
    /// An entry's bytes, in pieces, so that a tensor is written from the buffer the attempt holds.
    struct Entry {
        var name: String
        var pieces: [Data]

        var bytes: Int {
            pieces.reduce(0) { $0 + $1.count }
        }
    }

    /// Writes the attempt's bundle to a file that must not be there yet. Ends early where the task
    /// is cancelled, and a throw leaves a partial file for the caller to remove.
    public static func write(_ attempt: AttemptRecord, to file: URL) throws {
        let entries = try entries(of: attempt)
        try pack([Entry(name: Manifest.name, pieces: [try JSONEncoder().encode(Manifest(attempt, entries: entries))])] + entries, to: file)
    }

    /// Writes the bundle an attempt has where nothing of it is known but its input: no model output,
    /// and the error `interrupted` as its result (11.8).
    public static func write(_ input: CaptureInput, context: AttemptContext, to file: URL) throws {
        try write(AttemptRecord(interrupted: input, context: context), to: file)
    }

    static func pack(_ entries: [Entry], to file: URL) throws {
        // `exclusiveCreate` fails on a file that exists, so none is ever opened to be written over (11.4).
        try ArchiveByteStream.withFileStream(
            path: FilePath(file.path), mode: .writeOnly, options: [.create, .exclusiveCreate], permissions: [.ownerReadWrite]
        ) { file in
            try ArchiveByteStream.withCompressionStream(using: .lzfse, writingTo: file) { compressed in
                try ArchiveStream.withEncodeStream(writingTo: compressed) { archive in
                    for entry in entries {
                        try Task.checkCancellation()
                        let header = ArchiveHeader()
                        header.append(.uint(key: .init("TYP"), value: UInt64(ArchiveHeader.EntryType.regularFile.rawValue)))
                        header.append(.string(key: .path, value: entry.name))
                        header.append(.blob(key: .data, size: UInt64(entry.bytes)))
                        try archive.writeHeader(header)
                        for piece in entry.pieces {
                            try piece.withUnsafeBytes { try archive.writeBlob(key: .data, from: $0) }
                        }
                    }
                }
            }
        }
    }

    static func entries(of attempt: AttemptRecord) throws -> [Entry] {
        let (input, blobs) = try encode(attempt.input) { path, data in Entry(name: "blobs/\(path)", pieces: [data]) }
        var entries = [Entry(name: "input.json", pieces: [input])] + blobs
        if let made = attempt.modelOutputs {
            let tensors = tensors(of: made)
            let (outputs, results) = try encode(made) { path, data in
                if let (name, tensor) = tensors[path] { return Entry(name: "outputs/\(name).tensors", pieces: [try TensorFile([tensor]).header(), data]) }
                return Entry(name: "outputs/" + path.replacing("volume.blobs.", with: "volume/"), pieces: [data])
            }
            entries += [Entry(name: "outputs.json", pieces: [outputs])] + results
        }
        return entries + [
            Entry(name: "food-database.json", pieces: [attempt.context.foodDatabase]),
            Entry(name: "estimate-order.json", pieces: [try JSONEncoder().encode(attempt.context.order)]),
            Entry(name: "result.json", pieces: [try JSONEncoder().encode(attempt.outcome)]),
        ]
    }

    /// The outputs that are tensors, by where `ModelOutputs` has their bytes: the segmenter's
    /// scores for each photo, and each photo's mask from the food finder.
    private static func tensors(of outputs: ModelOutputs) -> [String: (name: String, tensor: TensorFile.Tensor)] {
        func scores(_ scores: ClassScores) -> TensorFile.Tensor {
            .init("scores", shape: [scores.classes, scores.size.height, scores.size.width], float16: scores.values)
        }
        func mask(_ mask: FoodMask) -> TensorFile.Tensor {
            .init("classes", shape: [mask.size.height, mask.size.width], uint8: mask.classes)
        }
        var tensors = ["top.values": ("segmenter-top", scores(outputs.top)), "foods.top.classes": ("foods-top", mask(outputs.foods.top))]
        tensors["oblique.values"] = outputs.oblique.map { ("segmenter-oblique", scores($0)) }
        tensors["foods.oblique.classes"] = outputs.foods.oblique.map { ("foods-oblique", mask($0)) }
        return tensors
    }

    /// The value's JSON with the name of an entry in place of each binary member, and those
    /// entries by name. Every binary member becomes one, so none can be left out of a bundle unseen.
    private static func encode(
        _ value: some Encodable, entry: @escaping @Sendable (_ path: String, _ data: Data) throws -> Entry
    ) throws -> (json: Data, entries: [Entry]) {
        let made = Made()
        let encoder = JSONEncoder()
        encoder.dataEncodingStrategy = .custom { data, encoder in
            let entry = try entry(encoder.codingPath.map(\.stringValue).joined(separator: "."), data)
            made.entries.withLock { $0.append(entry) }
            var container = encoder.singleValueContainer()
            try container.encode(entry.name)
        }
        let json = try encoder.encode(value)
        return (json, made.entries.withLock { $0.sorted { $0.name < $1.name } })
    }

    private final class Made: Sendable {
        let entries = Mutex<[Entry]>([])
    }
}

extension CaptureBundle.Manifest {
    fileprivate init(_ attempt: AttemptRecord, entries: [CaptureBundle.Entry]) {
        self.init(
            attempt: attempt.input.attempt, time: attempt.input.top.takenAt, buildStamp: attempt.context.buildStamp, models: attempt.models,
            foodListVersion: attempt.context.foodListVersion, foodDatabaseEdition: attempt.context.foodDatabaseEdition,
            path: attempt.input.path, result: AttemptResult(attempt.outcome),
            entries: entries.map { Entry(name: $0.name, bytes: $0.bytes, sha256: SHA256.hex(of: $0.pieces)) }
        )
    }
}

// MARK: Reading

extension CaptureBundle {
    /// Reads and checks every entry. Throws where the archive is cut short, or holds anything but
    /// the entries its manifest lists, in their order, each with the size and checksum listed.
    public init(contentsOf file: URL) throws {
        let (manifest, entries) = try Self.unpack(file)
        self.manifest = manifest
        input = try Self.decode("input.json", entries)
        modelOutputs = entries["outputs.json"] == nil ? nil : try Self.decode("outputs.json", entries)
        outcome = try JSONDecoder().decode(EstimateOutcome.self, from: Self.entry("result.json", entries))
        foodDatabase = try Self.entry("food-database.json", entries)
        order = try JSONDecoder().decode(EstimateOrder.self, from: Self.entry("estimate-order.json", entries))
    }

    static func unpack(_ file: URL) throws -> (manifest: Manifest, entries: [String: Data]) {
        try ArchiveByteStream.withFileStream(path: FilePath(file.path), mode: .readOnly, options: [], permissions: []) { file in
            try ArchiveByteStream.withDecompressionStream(readingFrom: file) { compressed in
                try ArchiveStream.withDecodeStream(readingFrom: compressed) { archive in
                    let manifest = try JSONDecoder().decode(Manifest.self, from: next(Manifest.name, in: archive) { $0 < 1 << 20 })
                    guard manifest.format == Manifest.format else { throw Malformed() }
                    var entries: [String: Data] = [:]
                    for listed in manifest.entries {
                        let data = try next(listed.name, in: archive) { $0 == listed.bytes }
                        guard SHA256.hex(of: [data]) == listed.sha256 else { throw Malformed() }
                        entries[listed.name] = data
                    }
                    guard try archive.readHeader() == nil else { throw Malformed() }
                    return (manifest, entries)
                }
            }
        }
    }

    /// The next entry, which has to be the one named. Its size is checked before memory is taken for it.
    private static func next(_ name: String, in archive: ArchiveStream, isSize: (Int) -> Bool) throws -> Data {
        guard let header = try archive.readHeader(), case .string(_, name)? = header.field(forKey: .path),
              case .blob(_, let size, _)? = header.field(forKey: .data), let bytes = Int(exactly: size), isSize(bytes)
        else { throw Malformed() }
        var data = Data(count: bytes)
        try data.withUnsafeMutableBytes { try archive.readBlob(key: .data, into: $0) }
        return data
    }

    private static func entry(_ name: String, _ entries: [String: Data]) throws -> Data {
        guard let data = entries[name] else { throw Malformed() }
        return data
    }

    /// The opposite of `encode`: each binary member is the entry it names, or the one tensor in it.
    private static func decode<Value: Decodable>(_ name: String, _ entries: [String: Data]) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dataDecodingStrategy = .custom { decoder in
            let name = try decoder.singleValueContainer().decode(String.self)
            let data = try entry(name, entries)
            guard name.hasSuffix(".tensors") else { return data }
            guard let tensor = try TensorFile(data).tensors.first else { throw Malformed() }
            return tensor.bytes
        }
        return try decoder.decode(Value.self, from: entry(name, entries))
    }
}

extension ArchiveHeader.FieldKey {
    fileprivate static var path: Self { Self("PAT") }
    fileprivate static var data: Self { Self("DAT") }
}

extension SHA256 {
    /// The checksum in lower-case hexadecimal of the pieces, one after another.
    static func hex(of pieces: some Sequence<Data>) -> String {
        var hash = SHA256()
        for piece in pieces { hash.update(data: piece) }
        return hash.finalize().hex
    }
}

extension Digest {
    /// Lower-case hexadecimal, as `shasum` writes it.
    var hex: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
