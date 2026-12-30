import Records
import SwiftUI

extension View {
    /// Asks for a quick add's name, filled in where it has one, and gives it to `save` (voice 9.1,
    /// estimation 10.14). Its `Save` is disabled while the name is not one a preset may have.
    func quickAddAlert(_ quickAdd: Binding<Preset?>, save: @escaping (Preset) -> Void) -> some View {
        let isPresented = Binding(get: { quickAdd.wrappedValue != nil }, set: { if !$0 { quickAdd.wrappedValue = nil } })
        let name = Binding(get: { quickAdd.wrappedValue?.name ?? "" }, set: { quickAdd.wrappedValue?.name = $0 })
        func valid() -> Preset? { quickAdd.wrappedValue.flatMap { try? Presets.validated($0) } }
        return alert("Save as quick-add", isPresented: isPresented) {
            TextField("Name", text: name)
            // Read at the tap: the system keeps the action of the first name typed while `Save` stays enabled.
            Button("Save") { valid().map(save) }
                .disabled(valid() == nil)
            Button("Cancel", role: .cancel) {}
        }
    }
}
