import Observation

/// The one router: which tab shows, and every sheet and cover in the app (platform 6).
/// `open` is a pure state transition; the views present and dismiss what this state names.
@MainActor @Observable public final class AppRouter {
    public private(set) var tab: AppTab = .home
    /// Bottom to top; at most one of capture or entry.
    public var surfaces: [Surface] { presented.map(\.surface) }
    /// The surface the router has asked to close.
    public private(set) var dismissing: Surface?

    private struct Presented {
        var surface: Surface
        var holdsWork = false
    }

    private var presented: [Presented] = []
    /// A destination waiting for the surfaces above it to close; tried again at each close (6.10, 6.11).
    public private(set) var pending: Destination?

    public init() {}

    public func select(_ tab: AppTab) {
        self.tab = tab
    }

    /// Links, launchers and in-app buttons. The first matching row of the design's table applies.
    public func open(_ destination: Destination) {
        if presented.isEmpty {
            switch destination {
            case .capture: presented = [Presented(surface: .capture)]
            case .entry(let mode): presented = [Presented(surface: .entry(mode))]
            case .graph: tab = .graph
            }
        } else if let surface = destination.surface, surfaces.contains(surface) {
            return                                      // already showing in this mode (6.12)
        } else if presented.contains(where: \.holdsWork) {
            pending = destination                       // opens when the surface closes (6.10)
        } else {
            pending = destination                       // close top-down, then open (6.11)
            dismissing = surfaces.last
        }
    }

    public func present(pageSheet name: String) {
        guard !surfaces.contains(.pageSheet(name)) else { return }
        presented.append(Presented(surface: .pageSheet(name)))
    }

    public func setHoldsWork(_ holds: Bool, for surface: Surface) {
        guard let index = surfaces.firstIndex(of: surface) else { return }
        presented[index].holdsWork = holds
    }

    /// Whether a presented surface holds unsaved input or an estimate in progress (6.10).
    public func holdsWork(_ surface: Surface) -> Bool {
        presented.contains { $0.surface == surface && $0.holdsWork }
    }

    /// The entry sheet's own mode menu. The new mode is what a later link is compared with (6.12).
    /// A close already asked of the entry surface names the new mode, so it still matches.
    public func setEntryMode(_ mode: EntryMode) {
        guard let index = surfaces.firstIndex(where: \.isEntry) else { return }
        presented[index].surface = .entry(mode)
        if dismissing?.isEntry == true {
            dismissing = .entry(mode)
        }
    }

    /// Called by the view when `surface` has closed. This is the only call that removes a surface.
    public func didDismiss(_ surface: Surface) {
        guard let index = surfaces.firstIndex(of: surface) else { return }
        presented.remove(at: index)
        if dismissing == surface {
            dismissing = nil
        }
        if let destination = pending {
            pending = nil
            open(destination)
        }
    }
}

private extension Destination {
    var surface: Surface? {
        switch self {
        case .capture: .capture
        case .entry(let mode): .entry(mode)
        case .graph: nil
        }
    }
}

private extension Surface {
    var isEntry: Bool {
        if case .entry = self { true } else { false }
    }
}
