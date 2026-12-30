import Foundation
import GRDB
import Platform
import Testing
@testable import Estimation
@testable import Training

/// The lines the checks on the phone read (training design, Testing Strategy): each quantity is
/// logged where it is measured, and nothing else of what was collected.
@MainActor
final class TrainingLogTests {
    private let database: TrainingDatabase
    private let suite = "TrainingLogTests-\(UUID())"
    private let defaults: UserDefaults
    private let developerMode: DeveloperMode
    private let bundles: BundleStore
    private let outbox: Outbox
    private let inbox: Inbox

    init() throws {
        database = try TrainingDatabase()
        defaults = try #require(UserDefaults(suiteName: suite))
        developerMode = DeveloperMode(defaults: defaults)
        developerMode.isOn = true
        bundles = BundleStore(storage: database.storage, log: database.training)
        let notes = NoteStore(storage: database.storage, log: database.training)
        let spoken = SpokenRequestStore(storage: database.storage, developerMode: developerMode, log: database.training)
        outbox = Outbox(storage: database.storage, notes: notes, spoken: spoken, developerMode: developerMode, buildStamp: "stamp", log: database.training)
        inbox = Inbox(storage: database.storage, bundles: bundles, log: database.training)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func recorder(inBackground: @escaping AttemptRecorder.Background = { await $0() }) -> AttemptRecorder {
        AttemptRecorder(
            storage: database.storage, bundles: bundles, developerMode: developerMode, defaults: defaults, freeBytes: { .max },
            inBackground: inBackground, publish: {}, log: database.training
        )
    }

    /// The numbers of a line of the event, by key. Fails where the line has a field that is not an attempt's identity or a whole number.
    private func numbers(_ line: String?, event: String, id: UUID? = nil) throws -> [String: Int] {
        let words = try #require(line).split(separator: " ")
        #expect(words.first == "event=\(event)")
        var numbers: [String: Int] = [:]
        for word in words.dropFirst() {
            let parts = word.split(separator: "=")
            if parts[0] == "id" {
                #expect(parts[1] == id?.uuidString ?? "")
            } else {
                let number = try #require(Int(parts[1]), "\(word)")
                numbers[String(parts[0])] = number
            }
        }
        return numbers
    }

    private func size(_ path: String) throws -> Int {
        try Data(contentsOf: database.directory.appending(path: "developer/\(path)")).count
    }

    // MARK: a bundle

    @Test func aBundleLeavesWhenItsWriteStartedAndThenItsSizeItsTimeAndTheMemoryItTook() async throws {
        let record = TestAttempt.record()
        let id = record.input.attempt
        let recorder = recorder(inBackground: { work in
            try? await Task.sleep(for: .milliseconds(120))
            await work()
        })
        let start = ContinuousClock.now
        await recorder.record(record, remote: nil).value
        let whole = Int((ContinuousClock.now - start) / .milliseconds(1))

        let lines = database.lines.all
        #expect(lines.count == 2)
        let started = try numbers(lines.first, event: "bundle.started", id: id)
        #expect(Set(started.keys) == ["ms"])
        // From when the recorder was told, and so with what came before the write.
        #expect(120...whole ~= started["ms"] ?? 0)
        let written = try numbers(lines.last, event: "bundle.written", id: id)
        #expect(Set(written.keys) == ["bytes", "ms", "peak_memory_bytes"])
        #expect(try written["bytes"] == size("bundles/\(id.uuidString).medatabundle"))
        #expect(0...(whole - 120) ~= written["ms"] ?? -1)
        #expect(try #require(written["peak_memory_bytes"]) > 1 << 20)
    }

    /// The most is held in the middle, and let go before the end.
    @Test func thePeakIsTheMostHeldWhileTheWorkRan() throws {
        let held = 256 << 20
        func work() {
            // Mapped, as what is freed to the allocator may stay with the process.
            let memory = mmap(nil, held, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
            memset(memory, 1, held)
            usleep(200_000)
            munmap(memory, held)
        }
        let before = BundleStore.peakMemory {}.bytes
        let during = BundleStore.peakMemory(during: work).bytes
        #expect(during - before > held * 3 / 4)
    }

    @Test func aBundleThatIsNotKeptLeavesNoLineOfAWrite() async throws {
        // No row of the log: its meal was deleted meanwhile.
        try await bundles.write(TestAttempt.record())
        #expect(database.lines.all == [])

        try database.refuseInserts(into: "bundle")
        await recorder().record(TestAttempt.record(), remote: nil).value
        #expect(database.lines.all.map { $0.split(separator: " ")[0] } == ["event=bundle.started", "event=bundle.failed"])
    }

    // MARK: the outbox and the inbox

    @Test func eachPublishLeavesTheSnapshotsSizeAndItsTime() async throws {
        await outbox.publish()
        let on = try numbers(database.lines.all.last, event: "outbox.published")
        #expect(Set(on.keys) == ["bytes", "ms"])
        #expect(try on["bytes"] == size("outbox/medata.sqlite") && on["ms"] ?? -1 >= 0)

        // There is no snapshot.
        developerMode.isOn = false
        await outbox.publish()
        #expect(database.lines.all.count == 2)
        #expect(try numbers(database.lines.all.last, event: "outbox.published")["bytes"] == 0)
    }

    @Test func eachReadingOfTheInboxLeavesHowManyBundlesWentAndTheirSize() async throws {
        for _ in 0..<3 { await recorder().record(TestAttempt.record(), remote: nil).value }
        await outbox.publish()
        let listed = try PullManifest(json: Data(contentsOf: database.directory.appending(path: "developer/outbox/manifest.json"))).bundles
        #expect(listed.count == 3)
        let folder = database.directory.appending(path: "developer/inbox")
        // One the phone does not have goes nowhere.
        let gone = PullManifest.Bundle(attempt: UUID(), bytes: 5000, sha256: listed[0].sha256)
        for (name, pulled) in [("a", [listed[0], gone]), ("b", [listed[1]])] {
            try PulledBundles(bundles: pulled).encoded().write(to: folder.appending(path: "pulled-\(name).json"))
            try Data().write(to: folder.appending(path: "pulled-\(name).ready"))
        }
        await inbox.process()
        #expect(database.lines.all.last == "event=inbox.processed count=2 bytes=\(listed[0].bytes + listed[1].bytes)")
        await inbox.process()
        #expect(database.lines.all.last == "event=inbox.processed count=0 bytes=0")
    }
}
