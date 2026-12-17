import Observation

extension Destination {
    /// The surface that shows this destination; the Graph is a tab, so it has none.
    var surface: Surface? {
        switch self {
        case .capture: .capture
        case .entry(let mode): .entry(mode)
        case .graph: nil
        }
    }
}

/// The one place that decides which tab shows and which sheets and covers are presented.
/// Views bind to `surfaces` and `dismissing`, and report back with `didDismiss`.
@MainActor @Observable public final class AppRouter {
    public private(set) var tab: AppTab = .home
    /// Bottom to top; at most one of capture or entry.
    public private(set) var surfaces: [Surface] = []
    /// The surface the router has asked to close.
    public private(set) var dismissing: Surface?

    /// The destination that opens once the surfaces in its way have closed.
    private(set) var pending: Destination?
    private var holdingWork: [Surface] = []

    public init() {}

    public func select(_ tab: AppTab) {
        self.tab = tab
    }

    /// Links, launchers and in-app buttons. The first matching row of the design's table applies.
    public func open(_ destination: Destination) {
        guard !surfaces.isEmpty else {
            if let surface = destination.surface {
                surfaces = [surface]
            } else {
                tab = .graph
            }
            return
        }
        if let surface = destination.surface, surfaces.contains(surface) { return }
        pending = destination
        if holdingWork.isEmpty { dismissing = surfaces.last }
    }

    /// Called by `.pageSheet` when a page presents one of its own sheets.
    public func present(pageSheet name: String) {
        guard !surfaces.contains(.pageSheet(name)) else { return }
        surfaces.append(.pageSheet(name))
    }

    /// A surface holds work while it has unsaved input or an estimate in progress.
    public func setHoldsWork(_ holds: Bool, for surface: Surface) {
        holdingWork.removeAll { $0 == surface }
        if holds, surfaces.contains(surface) { holdingWork.append(surface) }
    }

    /// The entry sheet's own mode menu.
    public func setEntryMode(_ mode: EntryMode) {
        func inNewMode(_ surface: Surface) -> Surface {
            if case .entry = surface { .entry(mode) } else { surface }
        }
        surfaces = surfaces.map(inNewMode)
        holdingWork = holdingWork.map(inNewMode)
        dismissing = dismissing.map(inNewMode)
    }

    /// Called when that surface has closed. Nothing else removes a surface.
    public func didDismiss(_ surface: Surface) {
        guard let index = surfaces.lastIndex(of: surface) else { return }
        surfaces.remove(at: index)
        holdingWork.removeAll { $0 == surface }
        if dismissing == surface { dismissing = nil }
        if let destination = pending {
            pending = nil
            open(destination)
        }
    }
}
