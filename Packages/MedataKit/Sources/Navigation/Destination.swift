import Foundation

// This module imports no SwiftUI, so its rules are tested with `swift test`.

public enum AppTab: Sendable { case home, graph, records, settings }

public enum EntryMode: Sendable { case intake, carbohydrate, insulin, glucose, activity }

/// Somewhere a link, a launcher or an in-app button can take the user.
public enum Destination: Equatable, Sendable {
    case capture, entry(EntryMode), graph

    /// Reads only the host and the first path component, so a link carries nothing but its destination.
    public init?(url: URL) {
        guard url.scheme == "medata" else { return nil }
        let first = url.pathComponents.first { $0 != "/" }
        switch (url.host(), first) {
        case ("capture", _): self = .capture
        case ("graph", _): self = .graph
        case ("entry", "carbohydrate"): self = .entry(.intake)  // the preset list
        case ("entry", "insulin"): self = .entry(.insulin)
        case ("entry", "glucose"): self = .entry(.glucose)
        case ("entry", "activity"): self = .entry(.activity)
        default: return nil
        }
    }
}

/// A sheet or cover that is presented.
public enum Surface: Equatable, Sendable {
    case capture, entry(EntryMode)  // presented by RootTabs
    case pageSheet(String)  // presented by a page, named by the page
}
