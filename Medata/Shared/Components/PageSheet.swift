import Navigation
import SwiftUI

extension View {
    /// The sheet modifier every page uses for its own sheets, so the router knows of each and can close it.
    /// `name` is the sheet's page name from the inventory.
    func pageSheet<Sheet: View>(
        _ name: String, isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        modifier(PageSheet(name: name, isPresented: isPresented, sheet: content))
    }
}

private struct PageSheet<Sheet: View>: ViewModifier {
    @Environment(AppRouter.self) private var router
    let name: String
    @Binding var isPresented: Bool
    let sheet: () -> Sheet

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) {
                if isPresented { router.present(pageSheet: name) }
            }
            .sheet(isPresented: shown) {
                isPresented = false
                router.didDismiss(.pageSheet(name))
            } content: {
                sheet()
            }
    }

    /// Closes when the page says so or when the router names this sheet in `dismissing`.
    private var shown: Binding<Bool> {
        Binding {
            isPresented && router.dismissing != .pageSheet(name)
        } set: {
            isPresented = $0
        }
    }
}
