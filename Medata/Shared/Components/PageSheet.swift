import Navigation
import SwiftUI

extension View {
    /// Presents one of a page's own sheets. The router records it as `.pageSheet(name)`, so a link
    /// can close it, and closes it by naming it in `dismissing` (platform design, Navigation module).
    /// `name` must differ between the sheets one page presents.
    func pageSheet<SheetContent: View>(
        _ name: String,
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> SheetContent
    ) -> some View {
        modifier(PageSheet(name: name, isPresented: isPresented, sheetContent: content))
    }
}

private struct PageSheet<SheetContent: View>: ViewModifier {
    @Environment(AppRouter.self) private var router
    let name: String
    @Binding var isPresented: Bool
    let sheetContent: () -> SheetContent

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: { router.didDismiss(.pageSheet(name)) }, content: sheetContent)
            .onChange(of: isPresented) {
                if isPresented { router.present(pageSheet: name) }
            }
            .onChange(of: router.dismissing) {
                if router.dismissing == .pageSheet(name) { isPresented = false }
            }
    }
}
