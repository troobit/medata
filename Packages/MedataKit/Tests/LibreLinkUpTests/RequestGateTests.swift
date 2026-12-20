import Foundation
import Testing
import WidgetShared
@testable import LibreLinkUp

/// The shared request limit (glucose 5.4, 5.5, 11.5).
struct RequestGateTests {
    private let directory: TemporaryDirectory
    private let gate: RequestGate

    init() throws {
        directory = try TemporaryDirectory()
        gate = RequestGate(directory: directory.url)
    }

    private func stored() throws -> RequestGate.State {
        try JSONDecoder().decode(RequestGate.State.self, from: Data(contentsOf: SharedContainer.gate(in: directory.url)))
    }

    private func store(_ state: RequestGate.State) throws {
        try JSONEncoder().encode(state).write(to: SharedContainer.gate(in: directory.url))
    }

    // MARK: One request in any 5 minutes (5.4)

    @Test func theFirstClaimIsGranted() {
        #expect(gate.claim(now: base))
    }

    @Test func aSecondClaim299SecondsLaterIsRefused() {
        #expect(gate.claim(now: base))
        #expect(!gate.claim(now: base + 299))
    }

    @Test func aSecondClaim300SecondsLaterIsGranted() {
        #expect(gate.claim(now: base))
        #expect(gate.claim(now: base + 300))
    }

    @Test func aClaimedSlotIsSpentWhetherOrNotARequestFollows() throws {
        #expect(gate.claim(now: base))

        // Nothing but the claim was done, and the slot is gone.
        #expect(try stored().lastRequestAt == base)
        #expect(!gate.claim(now: base + 1))
    }

    @Test func aRefusedClaimDoesNotMoveTheLastRequest() throws {
        #expect(gate.claim(now: base))
        #expect(!gate.claim(now: base + 200))

        #expect(try stored().lastRequestAt == base)
        #expect(gate.claim(now: base + 300))
    }

    @Test func aLastRequestInTheFutureRefuses() throws {
        try store(RequestGate.State(lastRequestAt: base + 3600))

        #expect(!gate.claim(now: base))
        #expect(try stored().lastRequestAt == base + 3600)
    }

    @Test func aLockThatCannotBeOpenedRefuses() throws {
        // A directory where the lock file should be cannot be opened for writing.
        try FileManager.default.createDirectory(at: SharedContainer.gateLock(in: directory.url), withIntermediateDirectories: true)

        #expect(!gate.claim(now: base))
        #expect(!FileManager.default.fileExists(atPath: SharedContainer.gate(in: directory.url).path(percentEncoded: false)))
    }

    @Test func aDirectoryThatCannotBeMadeRefuses() throws {
        let file = directory.url.appending(path: "file")
        try Data().write(to: file)

        #expect(!RequestGate(directory: file.appending(path: "glucose", directoryHint: .isDirectory)).claim(now: base))
    }

    @Test func theGateMakesItsDirectory() {
        let gate = RequestGate(directory: directory.url.appending(path: "glucose", directoryHint: .isDirectory))

        #expect(gate.claim(now: base))
        #expect(!gate.claim(now: base + 1))
    }

    // MARK: Slow mode (5.5)

    @Test func oneRateSignalStartsSlowMode() {
        #expect(gate.claim(now: base))
        gate.recordTooFrequent()

        #expect(!gate.claim(now: base + 899))
        #expect(gate.claim(now: base + 900))
    }

    @Test func twoForcedSignInsWithinAnHourStartSlowMode() {
        #expect(gate.claim(now: base))
        gate.recordForcedSignIn(now: base)
        #expect(gate.claim(now: base + 300))
        gate.recordForcedSignIn(now: base + 3599)

        #expect(gate.claim(now: base + 3600))
        #expect(!gate.claim(now: base + 3600 + 899))
        #expect(gate.claim(now: base + 3600 + 900))
    }

    @Test func oneForcedSignInDoesNotStartSlowMode() {
        gate.recordForcedSignIn(now: base)

        #expect(gate.claim(now: base))
        #expect(gate.claim(now: base + 300))
    }

    @Test func twoForcedSignIns61MinutesApartDoNotStartSlowMode() throws {
        gate.recordForcedSignIn(now: base)
        gate.recordForcedSignIn(now: base + 61 * 60)

        #expect(try stored().interval == 300)
        #expect(try stored().forcedSignIns == [base + 61 * 60])
    }

    @Test func onlyResetRestoresTheInterval() throws {
        gate.recordTooFrequent()
        #expect(gate.claim(now: base))
        #expect(gate.claim(now: base + 900))
        // Time passing and granted claims do not end slow mode.
        #expect(!gate.claim(now: base + 900 + 300))
        #expect(try stored().interval == 900)

        gate.reset()

        #expect(try stored().interval == 300)
        #expect(try stored().forcedSignIns.isEmpty)
        #expect(gate.claim(now: base + 1200))
    }

    @Test func aForcedSignInIsNeededUntilTheAppSignsInAgainOrTheUserReconnects() {
        #expect(!gate.needsSignIn)
        gate.recordForcedSignIn(now: base)
        #expect(gate.needsSignIn)
        gate.recordSignedIn()
        #expect(!gate.needsSignIn)

        gate.recordForcedSignIn(now: base)
        gate.reset()
        #expect(!gate.needsSignIn)
    }

    @Test func resetKeepsTheLastRequest() {
        #expect(gate.claim(now: base))

        gate.reset()

        #expect(!gate.claim(now: base + 299))
    }

    // MARK: Next opening

    @Test func theNextOpeningIsNowWhenOpen() {
        #expect(gate.nextOpening(now: base) == base)

        #expect(gate.claim(now: base))
        #expect(gate.nextOpening(now: base + 300) == base + 300)
        #expect(gate.nextOpening(now: base + 5000) == base + 5000)
    }

    @Test func theNextOpeningIsTheLastRequestPlusTheInterval() {
        #expect(gate.claim(now: base))
        #expect(gate.nextOpening(now: base + 10) == base + 300)

        gate.recordTooFrequent()
        #expect(gate.nextOpening(now: base + 10) == base + 900)
    }

    @Test func askingForTheNextOpeningSpendsNothing() {
        _ = gate.nextOpening(now: base)

        #expect(gate.claim(now: base))
    }

    // MARK: Two processes (5.4, 11.5)

    @Test func twoProcessesClaimingAtOnceGetOneGrant() throws {
        let helper = try #require(Self.helper, "GateClaimHelper was not built beside the tests")
        for round in 0..<10 {
            // Each round is a new slot; both processes claim it at the same moment.
            let now = base + Double(round) * 300
            let start = Date.now.timeIntervalSince1970 + 0.3
            let claims = try (0..<2).map { _ in try Self.launch(helper, [directory.url.path(percentEncoded: false), String(now.timeIntervalSince1970), String(start)]) }
            let answers = claims.map { claim -> String in
                claim.process.waitUntilExit()
                return String(decoding: claim.output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            #expect(answers.sorted() == ["granted", "refused"], "round \(round)")
        }
    }

    private static func launch(_ executable: URL, _ arguments: [String]) throws -> (process: Process, output: Pipe) {
        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = output
        try process.run()
        return (process, output)
    }

    /// The helper executable, which the package builds into the directory the test bundle is in.
    private static var helper: URL? {
        let url = Bundle(for: InTestBundle.self).bundleURL.deletingLastPathComponent().appending(path: "GateClaimHelper")
        return FileManager.default.isExecutableFile(atPath: url.path(percentEncoded: false)) ? url : nil
    }
}

/// Names the test bundle.
private final class InTestBundle {}
