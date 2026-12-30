// Navigation: AppRouter and the values it routes, without SwiftUI (platform decision Q5).
// Depends on nothing. Design: specs/platform/design.md, Navigation module.

import Foundation

/// The four tabs. Capture is not one of them: it is a surface the tab bar opens.
public enum AppTab: Sendable {
    case home, graph, records, settings
}

/// The entry sheet's modes. `intake` is carbohydrate mode showing the preset list, `carbohydrate`
/// is carbohydrate mode showing the amount form (records design, Entry sheet).
public enum EntryMode: Sendable {
    case intake, carbohydrate, insulin, glucose, activity
}

/// Where a link, a launcher or an in-app button can take the user (platform 6.7).
public enum Destination: Equatable, Sendable {
    case capture, entry(EntryMode), graph, records
    /// The entry sheet, listening (voice 10.3).
    case speak

    private static let scheme = "medata"

    /// Reads only the scheme, the host and the first path component, so query items and further
    /// path components carry nothing (6.9). Anything but a `medata` link is nil. A carbohydrate
    /// link opens the preset list (records 3.1).
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        let first = url.pathComponents.first { $0 != "/" }
        switch (url.host(), first) {
        case ("capture", _): self = .capture
        case ("graph", _): self = .graph
        case ("records", _): self = .records
        case ("speak", _): self = .speak
        case ("entry", "carbohydrate"): self = .entry(.intake)
        case ("entry", "insulin"): self = .entry(.insulin)
        case ("entry", "glucose"): self = .entry(.glucose)
        case ("entry", "activity"): self = .entry(.activity)
        default: return nil
        }
    }

    /// The link back: `Destination(url: d.url) == d` for every destination a link reaches. The amount
    /// form has no link of its own and gives carbohydrate mode's.
    public var url: URL {
        switch self {
        case .capture: Self.link("capture")
        case .graph: Self.link("graph")
        case .records: Self.link("records")
        case .speak: Self.link("speak")
        case .entry(.intake), .entry(.carbohydrate): Self.link("entry/carbohydrate")
        case .entry(.insulin): Self.link("entry/insulin")
        case .entry(.glucose): Self.link("entry/glucose")
        case .entry(.activity): Self.link("entry/activity")
        }
    }

    /// Every path given is one of the constants above, so the string is always a URL.
    private static func link(_ path: String) -> URL {
        URL(string: "\(scheme)://\(path)")!
    }
}

/// A sheet or cover. `RootTabs` presents capture and entry; a page presents its own sheets,
/// named by the page, through `.pageSheet`.
public enum Surface: Equatable, Sendable {
    case capture, entry(EntryMode)
    case pageSheet(String)
}
