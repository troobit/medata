import Foundation
import Records
import Testing
import Voice

/// The records voice wrote last, which `undo the last record` goes back through (voice 5.2).
struct VoiceJournalTests {
    private let suite = DefaultsSuite()
    private var journal: VoiceJournal { VoiceJournal(defaults: suite.defaults) }

    @Test func itIsEmptyUntilSomethingIsAdded() {
        #expect(journal.newestFirst().isEmpty)
    }

    @Test func theNewestIsFirstWhicheverTableItIsIn() {
        let (dose, food) = (RecordRef.event(UUID()), RecordRef.event(UUID()))
        journal.add(dose)
        journal.add(.reading(7))
        journal.add(food)
        #expect(journal.newestFirst() == [food, .reading(7), dose])
    }

    @Test func aRemovedOneIsGoneAndTheOthersKeepTheirOrder() {
        (1...3).forEach { journal.add(.reading($0)) }
        journal.remove(.reading(2))
        #expect(journal.newestFirst() == [.reading(3), .reading(1)])
        journal.remove(.reading(9))
        #expect(journal.newestFirst() == [.reading(3), .reading(1)])
    }

    @Test func theTwentyFirstDropsTheOldest() {
        (1...21).forEach { journal.add(.reading($0)) }
        #expect(journal.newestFirst() == (2...21).reversed().map { .reading($0) })
    }

    @Test func itIsOneJSONArrayUnderItsKey() throws {
        let event = UUID()
        journal.add(.event(event))
        journal.add(.reading(7))
        let data = try #require(suite.defaults.data(forKey: "voice.recorded"))
        #expect(try JSONDecoder().decode([RecordRef].self, from: data) == [.reading(7), .event(event)])
        #expect(try (JSONSerialization.jsonObject(with: data) as? [Any])?.count == 2)
    }
}
