import Foundation
import os

/// One value in a log line. There is no case for a measured quantity, a free string or data, so logging
/// a health value, an image or a credential needs a deliberate change to this type (platform 2.5).
public enum LogField: Sendable {
    case id(UUID), count(Int), ms(Int), flag(Bool), code(String)

    var rendered: String {
        switch self {
        case .id(let id): "id=\(id.uuidString)"
        case .count(let count): "count=\(count)"
        case .ms(let milliseconds): "ms=\(milliseconds)"
        case .flag(let flag): "flag=\(flag)"
        case .code(let code): "code=\(code)"
        }
    }
}

/// Whether a build estimates with the bundled models or with the stubs of `MODEL_STUB`.
public enum ModelSource: String, Sendable {
    case model, stub
}

/// The diagnostic log: lines of `event=<name>` and `key=value` fields in the system log.
public struct Log: Sendable {
    private let logger: Logger

    public init(category: String) {
        logger = Logger(subsystem: "rtob.MeData", category: category)
    }

    public func info(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.info("\(line, privacy: .public)")
    }

    /// The level for anything emitted more than once a second (platform 5.3).
    public func debug(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.debug("\(line, privacy: .public)")
    }

    public func error(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.error("\(line, privacy: .public)")
    }

    /// The line logged once at every launch (platform 5.2).
    public func launch(modelSource: ModelSource, developerMode: Bool) {
        let line = Self.line("launch", Self.launchFields(modelSource: modelSource, developerMode: developerMode))
        logger.info("\(line, privacy: .public)")
    }

    /// Stamp, configuration, model source, developer mode, in that order.
    static func launchFields(modelSource: ModelSource, developerMode: Bool) -> [LogField] {
        [.code(BuildInfo.stamp), .code(BuildInfo.configuration), .code(modelSource.rawValue), .flag(developerMode)]
    }

    static func line(_ event: StaticString, _ fields: [LogField]) -> String {
        (["event=\(event)"] + fields.map(\.rendered)).joined(separator: " ")
    }
}
