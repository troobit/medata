import Dosing
import Navigation
import SwiftUI

/// The question a saved insulin dose raises about a scheduled dose it may replace (dosing 11.10).
/// It is held here, in memory only: one left unanswered when the app stops is gone.
@Observable
final class ScheduleQuestionHolder {
    var asked: ScheduleQuestion?
}

extension View {
    /// `Is this your 19:30 basal?` with `Yes` and `No`, attached once, to `RootTabs`. It shows
    /// once the surface the dose was saved from has closed. `Yes` calls `confirm`; `No` writes nothing.
    func scheduleQuestion(_ holder: ScheduleQuestionHolder, confirm: @escaping (ScheduleQuestion) -> Void) -> some View {
        modifier(ScheduleQuestionAlert(holder: holder, confirm: confirm))
    }
}

private struct ScheduleQuestionAlert: ViewModifier {
    @Environment(AppRouter.self) private var router
    let holder: ScheduleQuestionHolder
    let confirm: (ScheduleQuestion) -> Void
    @State private var shows = false

    func body(content: Content) -> some View {
        content
            .alert(holder.asked?.text ?? "", isPresented: $shows, presenting: holder.asked) { question in
                Button("Yes") {
                    confirm(question)
                    holder.asked = nil
                }
                Button("No", role: .cancel) { holder.asked = nil }
            }
            .onChange(of: waits, initial: true) { shows = waits }
    }

    /// A question is held and nothing is presented over the tabs.
    private var waits: Bool {
        holder.asked != nil && router.surfaces.isEmpty
    }
}
