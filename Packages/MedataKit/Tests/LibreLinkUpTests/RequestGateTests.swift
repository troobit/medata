import Foundation
@testable import LibreLinkUp
import Testing
import WidgetShared

/// The request limit the app and the widgets share (glucose 5.4, 5.5, 11.5).
final class RequestGateTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "RequestGateTests-\(UUID())", directoryHint: .isDirectory)
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var gate: RequestGate { RequestGate(directory: directory) }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    // MARK: One request in any 5 minutes (5.4)

    @Test func twoClaims299SecondsApartGrantOnlyTheFirst() {
        #expect(gate.claim(now: t0))
        #expect(!gate.claim(now: at(299)))
    }

    @Test func twoClaims300SecondsApartAreBothGranted() {
        #expect(gate.claim(now: t0))
        #expect(gate.claim(now: at(300)))
    }

    @Test func aClaimedSlotIsSpentWhetherOrNotARequestFollows() {
        #expect(gate.claim(now: t0))
        // No request was sent; the slot is still spent.
        #expect(!gate.claim(now: at(1)))
        #expect(!gate.claim(now: at(299)))
    }

    @Test func everyGateOnTheDirectorySharesOneLimit() {
        #expect(RequestGate(directory: directory).claim(now: t0))
        #expect(!RequestGate(directory: directory).claim(now: at(10)))
    }

    @Test func aLastRequestInTheFutureRefuses() {
        #expect(gate.claim(now: at(3_600)))
        #expect(!gate.claim(now: t0))
    }

    @Test func aLockThatCannotBeOpenedRefuses() throws {
        // A directory where the lock file should be cannot be opened for writing.
        try FileManager.default.createDirectory(at: directory.appending(path: SharedContainer.gateLock), withIntermediateDirectories: true)
        #expect(!gate.claim(now: t0))
    }

    // MARK: Slow mode (5.5)

    @Test func oneTooFrequentSignalMakesTheLimitOneIn15Minutes() {
        #expect(gate.claim(now: t0))
        gate.recordTooFrequent()
        #expect(!gate.claim(now: at(300)))
        #expect(!gate.claim(now: at(899)))
        #expect(gate.claim(now: at(900)))
    }

    @Test func twoForcedSignInsWithinAnHourMakeTheLimitOneIn15Minutes() {
        gate.recordForcedSignIn(now: t0)
        #expect(gate.claim(now: t0))
        #expect(gate.claim(now: at(300)))

        gate.recordForcedSignIn(now: at(59 * 60))
        #expect(gate.claim(now: at(59 * 60)))
        #expect(!gate.claim(now: at(59 * 60 + 300)))
        #expect(gate.claim(now: at(59 * 60 + 900)))
    }

    @Test func twoForcedSignIns61MinutesApartLeaveTheLimitAsItWas() {
        gate.recordForcedSignIn(now: t0)
        gate.recordForcedSignIn(now: at(61 * 60))
        #expect(gate.claim(now: at(61 * 60)))
        #expect(gate.claim(now: at(61 * 60 + 300)))
    }

    @Test func onlyResetRestoresTheLimitOf5Minutes() {
        gate.recordTooFrequent()
        #expect(gate.claim(now: t0))
        // Time alone does not end slow mode.
        #expect(gate.claim(now: at(86_400)))
        #expect(!gate.claim(now: at(86_400 + 300)))

        gate.reset()
        #expect(gate.claim(now: at(86_400 + 300)))
        #expect(!gate.claim(now: at(86_400 + 599)))
        #expect(gate.claim(now: at(86_400 + 600)))
    }

    @Test func resetForgetsEarlierForcedSignIns() {
        gate.recordForcedSignIn(now: t0)
        gate.reset()
        gate.recordForcedSignIn(now: at(60))
        #expect(gate.claim(now: at(60)))
        #expect(gate.claim(now: at(360)))
    }

    // MARK: Next opening

    @Test func theNextOpeningIsTheLastRequestPlusTheIntervalOrNowWhenOpen() {
        #expect(gate.nextOpening(now: t0) == t0)
        #expect(gate.claim(now: t0))
        #expect(gate.nextOpening(now: at(10)) == at(300))
        #expect(gate.nextOpening(now: at(400)) == at(400))

        gate.recordTooFrequent()
        #expect(gate.nextOpening(now: at(400)) == at(900))
    }

    // MARK: Two processes (5.4, 11.5)

    @Test func twoProcessesClaimingAtOnceGetOneGrant() throws {
        let helper = Bundle(for: StubTransport.self).bundleURL.deletingLastPathComponent().appending(path: "GateClaimer")
        for round in 0..<5 {
            let shared = directory.appending(path: "round-\(round)", directoryHint: .isDirectory)
            // Both wait for one wall-clock moment, so their claims meet.
            let moment = String(Date.now.addingTimeInterval(0.5).timeIntervalSince1970)
            let claims = try (0..<2).map { _ in
                let process = Process()
                process.executableURL = helper
                process.arguments = [shared.path(percentEncoded: false), moment, String(t0.timeIntervalSinceReferenceDate)]
                let output = Pipe()
                process.standardOutput = output
                try process.run()
                return (process, output)
            }
            let answers = claims.map { process, output in
                process.waitUntilExit()
                return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            #expect(answers.sorted() == ["granted", "refused"], "round \(round)")
        }
    }
}
