import Foundation
import Records
import Testing
import Voice

/// The list of what voice wrote last (voice 5.2): what `undo` works back through.
final class VoiceJournalTests {
    private let suite = "VoiceJournalTests-\(UUID())"
    private let defaults: UserDefaults
    private let journal: VoiceJournal

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        journal = VoiceJournal(defaults: defaults)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @Test func nothingIsListedUntilSomethingIsAdded() {
        #expect(journal.newestFirst().isEmpty)
    }

    @Test func theNewestIsFirst() {
        let (dose, reading, walk) = (RecordRef.event(UUID()), RecordRef.reading(7), RecordRef.event(UUID()))
        journal.add(dose)
        journal.add(reading)
        journal.add(walk)

        #expect(journal.newestFirst() == [walk, reading, dose])
    }

    @Test func removeTakesOneRecordOutAndKeepsTheOrder() {
        let refs = (1...3).map { RecordRef.reading($0) }
        refs.forEach(journal.add)

        journal.remove(refs[1])
        #expect(journal.newestFirst() == [refs[2], refs[0]])

        journal.remove(.event(UUID()))
        #expect(journal.newestFirst() == [refs[2], refs[0]], "a record that is not listed changes nothing")
    }

    @Test func theTwentyFirstAddDropsTheOldest() {
        let refs = (1...21).map { RecordRef.reading($0) }
        refs.prefix(20).forEach(journal.add)
        #expect(journal.newestFirst().count == 20)

        journal.add(refs[20])

        #expect(journal.newestFirst() == refs.dropFirst().reversed())
    }

    @Test func anEventAndAReadingOfOneNumberAreTwoRecords() {
        let id = UUID()
        journal.add(.event(id))
        journal.add(.reading(1))
        journal.add(.event(id))

        #expect(journal.newestFirst() == [.event(id), .reading(1)], "a record added again moves to the front")
    }

    @Test func theStoredValueIsOneJSONArrayUnderItsKey() throws {
        let id = UUID()
        journal.add(.event(id))
        journal.add(.reading(12))

        let text = try #require(defaults.string(forKey: "voice.recorded"))
        let stored = try JSONDecoder().decode([RecordRef].self, from: Data(text.utf8))
        #expect(stored == [.reading(12), .event(id)])
        #expect(try JSONSerialization.jsonObject(with: Data(text.utf8)) is [Any])
    }

    @Test func aSecondJournalOverTheSameStoreReadsWhatTheFirstWrote() {
        journal.add(.reading(3))
        #expect(VoiceJournal(defaults: defaults).newestFirst() == [.reading(3)])
    }

    @Test func aStoredValueThatCannotBeReadIsAnEmptyList() {
        defaults.set("not json", forKey: "voice.recorded")
        #expect(journal.newestFirst().isEmpty)
        journal.add(.reading(1))
        #expect(journal.newestFirst() == [.reading(1)])
    }
}
