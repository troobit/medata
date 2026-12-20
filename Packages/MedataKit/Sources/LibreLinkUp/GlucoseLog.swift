import Foundation
import Platform

/// The lines logged under the category `glucose` that the phone checks of the glucose design
/// read. They are built here, in the one module the app and the widget extension both link, so
/// both write the same lines. Each holds counts, durations, flags and fixed codes only: no
/// reading, no time of a reading and no account detail (platform 2.5).
///
/// `LogField` has no labelled count, so counts in one line are told apart by position.
public enum GlucoseLog {
    private static let log = Log(category: "glucose")

    /// Logs `line`. None of these is emitted more than once a second, so all are `info` (platform 5.3).
    public static func write(_ line: LogLine) {
        log.info(line)
    }

    /// What made the app read Apple Health (glucose 4.2, 4.3).
    public enum HealthTrigger: String, Sendable {
        case observer
        case appOpen = "app_open"
        case protectedData = "protected_data"
    }

    /// What made a readings request (glucose 5.3, 11.5). Only `widget` is the widget extension's.
    public enum FetchTrigger: String, Sendable {
        case foreground
        case appOpen = "app_open"
        case backgroundTask = "background_task"
        case widget

        var caller: String {
            self == .widget ? "widget" : "app"
        }
    }

    /// One delivery stored. Counts in order: stored, refused, newly disputed.
    public static func ingest(source: String, stored: Int, refused: Int, disputed: Int, duration: Duration) -> LogLine {
        LogLine("ingest", .code(source), .count(stored), .count(refused), .count(disputed), ms(duration))
    }

    /// One Apple Health read. Counts in order: samples read, readings stored.
    public static func healthRead(_ trigger: HealthTrigger, samples: Int, stored: Int) -> LogLine {
        LogLine("health_read", .code(trigger.rawValue), .count(samples), .count(stored))
    }

    /// One claim on the request gate, with the caller, `app` or `widget` (glucose 5.4).
    public static func gateClaim(granted: Bool, by trigger: FetchTrigger) -> LogLine {
        LogLine("gate_claim", .flag(granted), .code(trigger.caller))
    }

    /// One readings request that was sent: the caller, the trigger, and `ok` or the failure.
    public static func fetch(_ trigger: FetchTrigger, failure: LibreLinkUpError?) -> LogLine {
        LogLine("libre_fetch", .code(trigger.caller), .code(trigger.rawValue), .code(failure?.rawValue ?? "ok"))
    }

    /// The app stored what the widgets fetched (glucose 11.5).
    public static func widgetDrain(points: Int) -> LogLine {
        LogLine("widget_drain", .count(points))
    }

    public static let sensorConnected = LogLine("sensor_connected")
    public static let sensorDisconnected = LogLine("sensor_disconnected")

    /// The system relaunched the app for the sensor and handed back this many peripherals (glucose 6.4).
    public static func sensorRestored(peripherals: Int) -> LogLine {
        LogLine("sensor_restored", .count(peripherals))
    }

    /// One sensor delivery stored: its readings, and the seconds from the latest reading's own
    /// time to the commit, as milliseconds (glucose 6.3).
    public static func sensorDelivery(points: Int, readingToCommit: TimeInterval) -> LogLine {
        LogLine("sensor_delivery", .count(points), .ms(Int((readingToCommit * 1000).rounded())))
    }

    /// The snapshot written and the widgets asked to reload, with the points it holds (glucose 7.5, 11.2).
    public static func snapshotWritten(points: Int, duration: Duration) -> LogLine {
        LogLine("snapshot_written", .count(points), ms(duration))
    }

    /// A widget built a timeline of this many entries; the flag is whether it is the chart widget's.
    public static func widgetTimeline(entries: Int, chart: Bool) -> LogLine {
        LogLine("widget_timeline", .count(entries), .flag(chart))
    }

    private static func ms(_ duration: Duration) -> LogField {
        .ms(Int(duration / .milliseconds(1)))
    }
}
