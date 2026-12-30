import Foundation
import Platform

/// Where a wired pull finds what the phone publishes, and leaves what it asks of the phone
/// (training design, Outbox and inbox).
public enum PullFolder {
    /// The folder of the app's data container that holds `outbox/` and `inbox/`: `developer/`, as
    /// `devicectl` names it and as the phone does. The two change together.
    public static let inContainer = "Library/Application Support/Medata/developer"
    static func url(in storage: Storage) -> URL { storage.developer }

    public static let manifest = "outbox/manifest.json"
    public static let snapshot = "outbox/medata.sqlite"
    /// Holds `pulled-<id>.json`, a `PulledBundles`, and the empty `pulled-<id>.ready` that says it is whole.
    public static let inbox = "inbox"
}

/// One of the JSON files the phone and a wired pull read of each other: keys in order, dates in
/// ISO 8601 to the second.
public protocol PullFile: Codable {}

extension PullFile {
    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Self.self, from: json)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// What the phone has ready for a pull to copy, each file with its size and checksum
/// (`outbox/manifest.json`; training 15.1, 15.2).
public struct PullManifest: Sendable, Equatable, PullFile {
    public struct File: Sendable, Codable, Equatable {
        public var bytes: Int
        public var sha256: String
    }

    /// `developer/notes/<id>.json`, and `<id>.png` where the note has a screenshot.
    public struct Note: Sendable, Codable, Equatable {
        public var id: UUID
        public var json: File
        public var screenshot: File?
    }

    /// `developer/bundles/<attempt>.medatabundle`.
    public struct Bundle: Sendable, Codable, Equatable {
        public var attempt: UUID
        public var bytes: Int
        public var sha256: String
    }

    /// `developer/spoken/<id>.json`, a kept spoken request.
    public struct Spoken: Sendable, Codable, Equatable {
        public var id: UUID
        public var bytes: Int
        public var sha256: String
    }

    public var format = 1
    /// Of this publish.
    public var id = UUID()
    public var publishedAt: Date
    /// While it is false there is nothing to copy, and no member below but the stamp.
    public var developerMode: Bool
    public var buildStamp: String
    public var databaseID: UUID?
    public var snapshot: File?
    public var notes: [Note] = []
    public var bundles: [Bundle] = []
    /// Nil in a manifest that lists none: with developer mode off, or written by a build without them.
    public var spoken: [Spoken]?

    public init(publishedAt: Date, developerMode: Bool, buildStamp: String) {
        self.publishedAt = publishedAt
        self.developerMode = developerMode
        self.buildStamp = buildStamp
    }
}

/// The bundles a finished pull has checked its copies of, which the phone may remove (training 15.9).
public struct PulledBundles: Sendable, Equatable, PullFile {
    public var bundles: [PullManifest.Bundle]

    public init(bundles: [PullManifest.Bundle]) {
        self.bundles = bundles
    }
}
