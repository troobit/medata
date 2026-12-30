import Foundation
import Testing
@testable import Estimation
@testable import MedataTools
@testable import Training

/// A pull stopped at every point between two changes and run again: the corpus ends as if it had
/// never been stopped, and no file crosses the cable twice (training 15.4, 15.6, 15.8, 15.9).
@MainActor
struct StoppedPullTests {
    private struct Stopped: Error {}

    /// The phone at three times, each as it is published: what a first pull has added, what the
    /// stopped pull is of, and what it is when the pull is run again.
    private struct Times {
        var before: FakeContainer
        var stopped: FakeContainer
        var later: FakeContainer
        /// Recorded by the time of the stopped pull, and deleted by the last.
        var deleted: UUID
        /// Deleted by the time of the stopped pull.
        var gone: UUID
        var phone: TestPhone
    }

    /// At the time of the stopped pull there are, of every kind: a capture that is new, one with a
    /// record that has changed, one never recorded, one deleted, a note that is linked and one that is not, a spoken request that is
    /// new, one since undone and one whose record is deleted.
    private func times() async throws -> Times {
        let phone = try TestPhone()
        let (gone, old) = (UUID(), try await phone.attempt())
        try await phone.attempt(gone, weighed: TestFoods.weighed(gone, carbohydrate: 30))
        for id in [gone, old] { try phone.note(id) }
        let (undone, removed) = (try phone.dose(4), try phone.dose(5))
        await phone.publish()
        let before = try phone.frozen()

        try phone.delete(gone)
        try phone.weigh(TestFoods.weighed(old, carbohydrate: 30))
        let deleted = try await phone.attempt(remote: TestAttempt.remote, corrections: [Correction(change: .portion(.half))])
        try await phone.attempt(isRecorded: false)
        try phone.note(deleted)
        try phone.note(screenshot: nil)
        try phone.dose(6)
        try phone.undo(undone)
        if case .event(let event) = removed.record { try phone.database.deleteEvent(event) }
        phone.spoken.cleanUp()
        await phone.publish()
        let stopped = try phone.frozen()

        try phone.delete(deleted)
        try phone.note(old)
        await phone.publish()
        return Times(before: before, stopped: stopped, later: try phone.frozen(), deleted: deleted, gone: gone, phone: phone)
    }

    /// Stops a pull at each point in turn, each time from the corpus `before` gives, and hands over what it left.
    private func atEachStop(of times: Times, removePulled: Bool = false, _ check: (TestCorpus, _ copied: [String], _ stop: Int) throws -> Void) throws {
        let base = try TestCorpus()
        try base.pull(times.before)
        // An earlier pull's list is in the inbox of neither.
        for stop in 1... {
            let test = try TestCorpus(copying: base)
            times.stopped.copied = []
            times.stopped.sent = []
            var reached = 0
            do {
                try test.pull(times.stopped, removePulled: removePulled, pause: {
                    reached += 1
                    if reached == stop { throw Stopped() }
                })
                // The pull has fewer points than this: each has been tried.
                #expect(stop > 20)
                return
            } catch is Stopped {
                try check(test, times.stopped.copied, stop)
            }
        }
    }

    @Test func runAgainOnTheSameManifestItEndsTheSame() async throws {
        let times = try await times()
        let whole = try TestCorpus()
        try whole.pull(times.before)
        #expect(try whole.pull(times.stopped).removed == [times.gone])
        let expected = try whole.state()

        try atEachStop(of: times) { test, copied, stop in
            times.stopped.copied = []
            try test.pull(times.stopped)
            #expect(try test.state() == expected, "stop \(stop)")
            // A stop is never in the middle of a copy, so each file is copied once.
            let all = (copied + times.stopped.copied).filter { $0 != PullFolder.manifest }
            #expect(Set(all).count == all.count, "stop \(stop)")
            #expect(try test.pull(times.stopped).capturesAdded == 0)
            #expect(times.stopped.copied.last == PullFolder.manifest)
        }
    }

    /// The phone publishes whenever the app is left, and here a meal of the stopped pull is deleted too.
    @Test func runAgainOnALaterManifestItEndsAsIfNeverStopped() async throws {
        let times = try await times()
        let whole = try TestCorpus()
        for phone in [times.before, times.stopped, times.later] { try whole.pull(phone) }
        let expected = try whole.state()
        #expect(!expected.files.keys.contains { $0.contains(times.deleted.uuidString) || $0.contains(times.gone.uuidString) })

        try atEachStop(of: times) { test, copied, stop in
            times.later.copied = []
            try test.pull(times.later)
            #expect(try test.state() == expected, "stop \(stop)")
            let all = (copied + times.later.copied).filter { ![PullFolder.manifest, PullFolder.snapshot].contains($0) }
            #expect(Set(all).count == all.count, "stop \(stop)")
        }
    }

    /// The phone's database was made anew after the stop, so the staging folder has the only copies.
    @Test func whatWasCopiedIsAddedThoughThePhoneNoLongerHasIt() async throws {
        let times = try await times()
        let anew = try TestPhone()
        await anew.publish()
        try atEachStop(of: times) { test, copied, stop in
            try test.pull(anew.container)
            let held = try test.state().names("captures")
            for bundle in copied where bundle.hasPrefix("bundles/") {
                #expect(held.contains(String(bundle.dropFirst("bundles/".count))), "stop \(stop)")
            }
            #expect(try test.state().names("staging") == [])
        }
    }

    /// The stopped pull asked for bundles and the next one does not.
    @Test func bundlesAlreadyCopiedAreAddedByAPullThatAsksForNone() async throws {
        let times = try await times()
        try atEachStop(of: times) { test, copied, stop in
            let had = try test.state().names("captures").union(copied.filter { $0.hasPrefix("bundles/") }.map { String($0.dropFirst("bundles/".count)) })
            times.stopped.copied = []
            try test.pull(times.stopped, bundles: false)
            #expect(!times.stopped.copied.contains { $0.hasPrefix("bundles/") })
            #expect(try test.state().names("captures") == had.subtracting(["\(times.gone.uuidString).medatabundle"]), "stop \(stop)")
            #expect(try test.state().names("staging") == [])
        }
    }

    /// Until `.ready` is sent the phone removes nothing, and a second run sends a list of its own.
    @Test func stoppedAtItsLastStepItAsksForNoBundleTheCorpusLacks() async throws {
        let times = try await times()
        let manifest = try PullManifest(json: Data(contentsOf: times.stopped.folder.appending(path: PullFolder.manifest)))
        let inbox = times.stopped.folder.appending(path: PullFolder.inbox)
        func ready() throws -> [PulledBundles] {
            let files = try Corpus.files(in: inbox).filter { $0.pathExtension == "ready" }
            return try files.map { try PulledBundles(json: Data(contentsOf: $0.deletingPathExtension().appendingPathExtension("json"))) }
        }
        try atEachStop(of: times, removePulled: true) { test, _, stop in
            // What the phone may remove now is in the corpus, whole.
            for bundle in try ready().flatMap(\.bundles) {
                #expect(test.corpus[Corpus.bundle(bundle.attempt)].checksum == bundle.sha256, "stop \(stop)")
                #expect(try test.capture(bundle.attempt)?.hasBundle == true, "stop \(stop)")
            }
            try inbox.removeIfThere()
            try test.pull(times.stopped, removePulled: true)
            #expect(try ready() == [PulledBundles(bundles: manifest.bundles)], "stop \(stop)")
            try inbox.removeIfThere()
        }
    }

    /// The process ended while a file was being copied, or the disk changed what was there.
    @Test func aPartOfAFileInTheStagingFolderIsCopiedAgain() async throws {
        let phone = try TestPhone()
        let (first, second) = (try await phone.attempt(), try await phone.attempt())
        await phone.publish()
        let test = try TestCorpus()
        let container = phone.container
        // Stopped once everything is copied.
        #expect(throws: Stopped.self) {
            try test.pull(container, pause: { if container.copied.count == 4 { throw Stopped() } })
        }
        let stage = try #require(try Corpus.files(in: test.corpus["staging"]).first)
        let changed = stage.appending(path: Corpus.bundle(first))
        let cut = stage.appending(path: Corpus.bundle(second))
        let whole = try Data(contentsOf: cut)
        try Data(Data(contentsOf: changed).reversed()).write(to: changed)
        try whole.prefix(whole.count / 2).write(to: cut.appendingPathExtension("partial"))
        try FileManager.default.removeItem(at: cut)

        let again = phone.container
        try test.pull(again)
        #expect(Set(again.copied) == [PullFolder.manifest, TestPhone.bundle(first), TestPhone.bundle(second)])
        let other = try TestCorpus()
        try other.pull(phone.container)
        #expect(try test.state() == other.state())
    }

    /// The index's transaction fails as a whole: the disk is full, for one.
    @Test func anIngestThatThrowsLeavesTheIndexAsItWas() async throws {
        let times = try await times()
        let test = try TestCorpus()
        try test.pull(times.before)
        let rows = try test.state().rows
        try test.execute("CREATE TRIGGER refuse BEFORE INSERT ON pulls BEGIN SELECT RAISE(ABORT, 'full'); END")
        #expect(throws: (any Error).self) { try test.pull(times.stopped) }
        #expect(try test.state().rows == rows)
        try test.execute("DROP TRIGGER refuse")
        times.stopped.copied = []
        try test.pull(times.stopped)
        #expect(times.stopped.copied == [PullFolder.manifest])
        let whole = try TestCorpus()
        for phone in [times.before, times.stopped] { try whole.pull(phone) }
        #expect(try test.state() == whole.state())
    }
}
