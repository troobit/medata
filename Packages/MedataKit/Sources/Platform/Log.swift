import Foundation
import os

/// Diagnostic lines in the system log, as `event=<event> key=value …` (platform 2.5, 5.2, 5.3).
///
/// A line carries only an event name and `LogField`s, so no glucose, insulin or carbohydrate
/// value, image or credential can reach the log without a change to `LogField` (2.5). Anything
/// emitted more than once a second uses `debug` (5.3).
public struct Log: Sendable {
    public enum Level: Sendable, Equatable {
        case debug, info, error
    }

    private let logger: Logger
    private let observer: (@Sendable (Level, String) -> Void)?

    /// `observer` is handed each line as it is logged, so a test can read the lines a component
    /// writes; the system log gets them all the same.
    public init(category: String, observer: (@Sendable (Level, String) -> Void)? = nil) {
        logger = Logger(subsystem: "rtob.MeData", category: category)
        self.observer = observer
    }

    public func info(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.info("\(line, privacy: .public)")
        observer?(.info, line)
    }

    public func debug(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.debug("\(line, privacy: .public)")
        observer?(.debug, line)
    }

    public func error(_ event: StaticString, _ fields: LogField...) {
        let line = Self.line(event, fields)
        logger.error("\(line, privacy: .public)")
        observer?(.error, line)
    }

    /// A line built elsewhere, so that what is logged is also what a test renders.
    public func info(_ line: LogLine) {
        let line = line.rendered
        logger.info("\(line, privacy: .public)")
        observer?(.info, line)
    }

    public func error(_ line: LogLine) {
        let line = line.rendered
        logger.error("\(line, privacy: .public)")
        observer?(.error, line)
    }

    /// The line logged once at every launch (5.2): the build stamp, the configuration, whether
    /// the models are bundled (`model`) or stubs (`stub`), whether developer mode is on, and the
    /// version of each model the build has, under the model's role.
    public func launch(stubModels: Bool, developerMode: Bool, models: [(role: String, version: String)]) {
        let line = Self.launchLine(
            stamp: BuildInfo.stamp, configuration: BuildInfo.configuration,
            stubModels: stubModels, developerMode: developerMode, models: models
        )
        logger.info("\(line, privacy: .public)")
        observer?(.info, line)
    }

    static func line(_ event: StaticString, _ fields: [LogField]) -> String {
        (["event=\(event)"] + fields.map(\.rendered)).joined(separator: " ")
    }

    static func launchLine(
        stamp: String, configuration: String, stubModels: Bool, developerMode: Bool, models: [(role: String, version: String)]
    ) -> String {
        "event=launch stamp=\(stamp) configuration=\(configuration) "
            + "model_source=\(stubModels ? "stub" : "model") developer_mode=\(developerMode)"
            + models.map { " \($0.role)=\($0.version)" }.joined()
    }
}

/// One line as a value: an event and its fields, and nothing else (2.5).
public struct LogLine: Sendable {
    let event: StaticString
    let fields: [LogField]

    public init(_ event: StaticString, _ fields: LogField...) {
        self.event = event
        self.fields = fields
    }

    /// The line as it is logged.
    public var rendered: String {
        Log.line(event, fields)
    }
}

/// What a log line may carry besides its event. There is no case for a measured quantity, a free
/// string or data (2.5); `code` is for short fixed identifiers such as a source or a failure kind.
public indirect enum LogField: Sendable {
    case id(UUID)
    case count(Int)
    case ms(Int)
    case flag(Bool)
    case code(String)
    /// One of the others under a key of its own, as `pending=14`. The key is text in the source.
    case named(StaticString, LogField)

    /// The time since `start` in whole milliseconds, for an operation with a stated bound.
    public static func ms(since start: ContinuousClock.Instant) -> LogField {
        .ms(Int((ContinuousClock.now - start) / .milliseconds(1)))
    }

    var rendered: String {
        "\(parts.key)=\(parts.value)"
    }

    private var parts: (key: String, value: String) {
        switch self {
        case .id(let id): ("id", id.uuidString)
        case .count(let count): ("count", "\(count)")
        case .ms(let ms): ("ms", "\(ms)")
        case .flag(let flag): ("flag", "\(flag)")
        case .code(let code): ("code", code)
        case .named(let key, let field): ("\(key)", field.parts.value)
        }
    }
}
