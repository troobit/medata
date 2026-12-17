@testable import Medata
import Testing

/// What happened, in order.
@MainActor private final class Events {
    var list: [String] = []
}

private struct WriteFailed: Error {}

@MainActor struct SaveButtonTests {
    private let events = Events()
    private let save = SaveRun()

    private func run(_ write: () async throws -> Void) async {
        await save.run(write) { events.list.append("feedback") } dismiss: { events.list.append("dismiss") }
    }

    @Test func buttonIsDisabledWhileTheWriteRuns() async {
        #expect(!save.isRunning)
        await run {
            #expect(save.isRunning)
        }
    }

    @Test func successFeedbackThenDismissFollowTheWrite() async {
        await run {
            await Task.yield()
            #expect(events.list.isEmpty)
            events.list.append("write")
        }
        #expect(events.list == ["write", "feedback", "dismiss"])
        #expect(!save.failed)
    }

    @Test func throwingWriteStaysOpenAndSaysSo() async {
        // The surface's values are its own state; the button touches nothing but its own.
        await run { throw WriteFailed() }
        #expect(events.list.isEmpty)
        #expect(save.failed)
        #expect(SaveButton.failureText == "Couldn't save")
        #expect(!save.isRunning)
    }

    @Test func aSecondTryClearsTheFailure() async {
        await run { throw WriteFailed() }
        await run {
            #expect(!save.failed)
        }
        #expect(events.list == ["feedback", "dismiss"])
    }

    @Test func aTapWhileTheWriteRunsWritesNothing() async {
        await run {
            await run { events.list.append("second write") }
        }
        #expect(events.list == ["feedback", "dismiss"])
    }
}
