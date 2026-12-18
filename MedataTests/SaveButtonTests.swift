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
            await action.run({ writes += 1 }, feedback: {}, dismiss: {})
        }, feedback: {}, dismiss: {})

        #expect(disabledDuringWrite)
        #expect(writes == 1)
    }

    @Test func theButtonStaysDisabledWhileTheSurfaceCloses() async {
        let action = SaveAction()
        var writes = 0
        await action.run({ writes += 1 }, feedback: {}, dismiss: {})
        // A press during the dismiss animation writes nothing.
        await action.run({ writes += 1 }, feedback: {}, dismiss: {})

        #expect(action.isSaving)
        #expect(writes == 1)
    }

    @Test func aWriteThatReturnsGivesFeedbackThenDismissesAndNeitherBeforeItReturns() async {
        let action = SaveAction()
        var steps: [String] = []
        await action.run({
            await Task.yield()
            steps.append("write returns")
        }, feedback: {
            steps.append("feedback")
        }, dismiss: {
            steps.append("dismiss")
        })

        #expect(steps == ["write returns", "feedback", "dismiss"])
    }

    @Test func aThrowingWriteKeepsTheSurfaceOpenAndShowsCouldntSave() async {
        let action = SaveAction()
        var steps: [String] = []
        await action.run({ throw WriteFailed() }, feedback: {
            steps.append("feedback")
        }, dismiss: {
            steps.append("dismiss")
        })

        #expect(steps.isEmpty)
        #expect(action.failed)
        #expect(!action.isSaving)
        #expect(SaveButton.failureLine == "Couldn't save")
    }
}
