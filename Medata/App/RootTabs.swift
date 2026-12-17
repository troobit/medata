import Navigation
import SwiftUI

/// The tab bar, the capture cover and the entry sheet.
struct RootTabs: View {
    /// Every `Tab` needs a selection value, so Capture has one, but the router's tab never becomes Capture.
    private enum Selection: Hashable {
        case tab(AppTab), capture
    }

    @Environment(AppRouter.self) private var router
    @State private var captureClosedByUser = false
    @State private var entryClosedByUser = false

    var body: some View {
        TabView(selection: selection) {
            Tab("Home", systemImage: "house", value: Selection.tab(.home)) {
                HomePage()
            }
            .accessibilityIdentifier("tab.home")
            Tab("Graph", systemImage: "chart.xyaxis.line", value: Selection.tab(.graph)) {
                GraphPage()
            }
            .accessibilityIdentifier("tab.graph")
            Tab("Records", systemImage: "list.bullet", value: Selection.tab(.records)) {
                RecordsPage()
            }
            .accessibilityIdentifier("tab.records")
            Tab("Settings", systemImage: "gearshape", value: Selection.tab(.settings)) {
                SettingsPage()
            }
            .accessibilityIdentifier("tab.settings")
            Tab("Capture", systemImage: "camera", value: Selection.capture, role: .prominent) {
                EmptyView()
            }
            .accessibilityIdentifier("tab.capture")
        }
        .fullScreenCover(isPresented: isPresented(captureSurface, closedByUser: $captureClosedByUser)) {
            captureClosedByUser = false
            router.didDismiss(.capture)
        } content: {
            NavigationStack {
                CapturePage()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { CloseButton() }
                    }
            }
        }
        .sheet(isPresented: isPresented(entrySurface, closedByUser: $entryClosedByUser)) {
            entryClosedByUser = false
            if let entrySurface { router.didDismiss(entrySurface) }
        } content: {
            NavigationStack {
                if case .entry(let mode) = entrySurface {
                    EntryPage(mode: mode)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { CloseButton() }
                        }
                }
            }
        }
    }

    /// The capture element of the router's surfaces.
    private var captureSurface: Surface? {
        router.surfaces.first { $0 == .capture }
    }

    /// The entry element of the router's surfaces, in whichever mode it is.
    private var entrySurface: Surface? {
        router.surfaces.first { if case .entry = $0 { true } else { false } }
    }

    private var selection: Binding<Selection> {
        Binding {
            .tab(router.tab)
        } set: { selection in
            switch selection {
            case .capture: router.open(.capture)
            case .tab(let tab): router.select(tab)
            }
        }
    }

    /// A surface shows while the router holds it, has not asked it to close, and the user has not closed it.
    /// The router drops it in `didDismiss`, once it has closed.
    private func isPresented(_ surface: Surface?, closedByUser: Binding<Bool>) -> Binding<Bool> {
        Binding {
            surface != nil && router.dismissing != surface && !closedByUser.wrappedValue
        } set: { presented in
            if !presented { closedByUser.wrappedValue = true }
        }
    }
}
