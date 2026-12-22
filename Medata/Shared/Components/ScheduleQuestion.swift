import Dosing
import SwiftUI

extension View {
    /// Asks once whether a dose taken early was the scheduled one: `Is this your 19:30 basal?`
    /// (dosing 11.10). `shows` is false while another surface is up, and the question waits for it to
    /// close. `No`, or no answer, changes nothing. Attached once, to `RootTabs`.
    func scheduleQuestion(_ question: Binding<ScheduleQuestion?>, shows: Bool, confirm: @escaping (ScheduleQuestion) -> Void) -> some View {
        let isPresented = Binding(get: { shows && question.wrappedValue != nil }, set: { if !$0 { question.wrappedValue = nil } })
        return alert(question.wrappedValue?.text ?? "", isPresented: isPresented, presenting: question.wrappedValue) { asked in
            Button("Yes") { confirm(asked) }
            Button("No", role: .cancel) {}
        }
    }
}
