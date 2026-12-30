import Records
import SwiftUI

extension View {
    /// The alert of `Save as quick-add` (estimation 10.14, voice 9.1): it asks only for a name, which the
    /// presenter fills in before it shows. `preset` is the quick add that name gives, and nil while a preset
    /// may not have the name, which disables `Save`. One tap on `Save` stores it.
    func quickAddAlert(isPresented: Binding<Bool>, name: Binding<String>, preset: Preset?, presets: Presets) -> some View {
        alert("Save as quick-add", isPresented: isPresented) {
            TextField("Name", text: name)
            Button("Save") {
                guard let preset else { return }
                try? presets.save(preset)
            }
            .disabled(preset == nil)
            Button("Cancel", role: .cancel) {}
        }
    }
}
