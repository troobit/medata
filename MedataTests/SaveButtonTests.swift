@testable import Medata
import Testing

/// A press of `SaveButton` (platform 6.15, 6.16), through `SaveAction`, which the button runs.
@MainActor
struct SaveButtonTests {
    private struct WriteFailed: Error {}

    @Test func theButtonIsDisabledWhileTheWriteRuns() async {
        let action = SaveAction()
        var disabledDuringWrite = false
        var writes = 0
        await action.run({
            disabledDuringWrite = action.isSaving
            writes += 1
            // A second press while the write runs does nothing.
            await action.run({ writes += 1 }, dismiss: {})
        }, dismiss: {})

        #expect(disabledDuringWrite)
        #expect(writes == 1)
        #expect(!action.isSaving)
    }

    @Test func aWriteThatReturnsGivesFeedbackThenDismissesAndNeitherBeforeItReturns() async {
        let action = SaveAction()
        var steps: [String] = []
        await action.run({
            await Task.yield()
            steps.append("write returns, feedback given \(action.successes) times")
        }, dismiss: {
            steps.append("dismiss, feedback given \(action.successes) times")
        })

        #expect(steps == [
            "write returns, feedback given 0 times",
            "dismiss, feedback given 1 times",
        ])
    }

    @Test func aThrowingWriteKeepsTheSurfaceOpenAndShowsCouldntSave() async {
        let action = SaveAction()
        var dismissed = false
        await action.run({ throw WriteFailed() }, dismiss: { dismissed = true })

        #expect(!dismissed)
        #expect(action.successes == 0)
        #expect(action.failed)
        #expect(!action.isSaving)
        #expect(SaveButton.failureLine == "Couldn't save")
    }
}
