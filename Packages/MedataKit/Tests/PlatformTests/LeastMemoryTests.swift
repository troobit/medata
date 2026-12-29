import Platform
import Synchronization
import Testing

/// `LeastMemory`: the least of what the system says is left while work runs (training 12.8, 18.7).
struct LeastMemoryTests {
    /// Gives each figure in turn, and then the last one again.
    private final class Readings: Sendable {
        private let left: Mutex<[Int]>

        init(_ figures: Int...) { left = Mutex(figures) }

        func next() -> Int { left.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] } }
        var isAtLast: Bool { left.withLock { $0.count == 1 } }
    }

    @Test func theLeastIsKnownWhileTheWorkRunsAndAtItsEnd() async throws {
        let readings = Readings(900, 300, 700, 500)
        let memory = LeastMemory { readings.next() }
        #expect(memory.bytes == nil)
        let value = await memory.during {
            #expect(memory.bytes == 900)
            while !readings.isAtLast { try? await Task.sleep(for: .milliseconds(5)) }
            #expect(memory.bytes == 300)
            return "done"
        }
        #expect(value == "done" && memory.bytes == 300)
    }

    @Test func aFallAsTheWorkEndsIsSeen() async {
        let readings = Readings(900, 100)
        let memory = LeastMemory { readings.next() }
        await memory.during {}
        #expect(memory.bytes == 100)
    }

    @Test func aThrowOfTheWorkLeavesTheFigure() async {
        struct Failed: Error {}
        let memory = LeastMemory { 400 }
        await #expect(throws: Failed.self) { try await memory.during { throw Failed() } }
        #expect(memory.bytes == 400)
    }

    @Test func whereTheSystemGivesNoFigureThereIsNone() async {
        let none = LeastMemory { 0 }
        await none.during {}
        #expect(none.bytes == nil)
        // A Mac gives none.
        let system = LeastMemory()
        await system.during {}
        #expect(system.bytes == nil)
    }
}
