import Foundation
import Observation
import Records
import Voice

/// What the entry sheet's microphone heard and what it understood of it (voice section 6). Each part of the
/// sentence is resolved as a request to Siri is, by the same resolver; nothing is written here.
@Observable final class SpokenEntryModel {
    /// Listening ends this long after the last word heard, so a record needs no touch but its save (Q21).
    static let pause = Duration.seconds(2)

    enum State: Equatable {
        case idle
        case listening(heard: String)
        case resolving(heard: String)
        case understood(heard: String, items: [Item])
    }

    /// One part of the sentence: a record to be, or words that are none.
    struct Item: Identifiable, Equatable {
        let id: UUID
        /// Nil where the words are no request. A time that was not taken has been removed from it.
        var request: SpokenRequest?
        /// Nil where there is no request.
        var resolution: Resolution?
        /// The part of the sentence this item came from.
        var words: String
        /// A time said that is later than now: the record's time is left at the present (6.5).
        var timeNotTaken: String?

        /// The time said, where it can be the record's. It is kept whatever else the record still lacks, so a
        /// dose whose kind is chosen on the sheet is not stored at the present instead.
        var time: Date?
    }

    private(set) var state = State.idle
    /// Its own state gives `preparing` and `unavailable`.
    let dictation: Dictation

    @ObservationIgnored private let parser: SentenceParser
    @ObservationIgnored private let resolver: VoiceResolver

    init(dictation: Dictation, parser: SentenceParser, resolver: VoiceResolver) {
        self.dictation = dictation
        self.parser = parser
        self.resolver = resolver
    }

    /// What was understood, once it has been.
    var items: [Item]? {
        if case .understood(_, let items) = state { items } else { nil }
    }

    /// The sentence heard, so far or in full.
    var heard: String? {
        switch state {
        case .idle: nil
        case .listening(let heard), .resolving(let heard), .understood(let heard, _): heard
        }
    }

    /// Starts listening, or stops and understands what was heard. Listening also stops by itself after `pause`.
    func toggle() {
        switch state {
        case .idle, .understood:
            guard dictation.state == .idle else { return }
            state = .listening(heard: "")
            dictation.start(pause: Self.pause) { [weak self] piece in self?.hear(piece) }
            Task {
                await dictation.ended()
                await understand()
            }
        case .listening:
            Task { await dictation.finish() }
        case .resolving:
            break
        }
    }

    /// Starts listening where it is not already: what Speak asks of a sheet it opens or finds open (10.3).
    func listen() {
        switch state {
        case .idle, .understood: toggle()
        case .listening, .resolving: break
        }
    }

    /// Resolves the item again with what the user chose for it.
    func choose(_ choice: VoiceResolver.Choice, for item: UUID) async {
        guard let request = items?.first(where: { $0.id == item })?.request else { return }
        let resolution = await resolver.resolve(request, choosing: choice)
        guard case .understood(let heard, var items) = state, let index = items.firstIndex(where: { $0.id == item }) else { return }
        items[index].resolution = resolution
        state = .understood(heard: heard, items: items)
    }

    /// Forgets what was heard, and stops hearing.
    func clear() {
        dictation.cancel()
        state = .idle
    }

    // MARK: Private

    private func hear(_ piece: String) {
        guard case .listening(let heard) = state else { return }
        state = .listening(heard: [heard, piece.trimmingCharacters(in: .whitespacesAndNewlines)].filter { !$0.isEmpty }.joined(separator: " "))
    }

    private func understand() async {
        guard case .listening(let heard) = state else { return }
        guard !heard.isEmpty else {
            state = .idle
            return
        }
        state = .resolving(heard: heard)
        var items: [Item] = []
        for parsed in parser.parse(heard) {
            items += await self.items(for: parsed)
        }
        // Cleared, or listening again, meanwhile.
        guard state == .resolving(heard: heard) else { return }
        state = .understood(heard: heard, items: items)
    }

    /// One item, or one for each of several foods said together that the lookup has nothing for as one phrase
    /// (`rice and peas`): the joined phrase is looked up first.
    private func items(for parsed: SentenceParser.Parsed) async -> [Item] {
        guard let request = parsed.request else { return [Item(id: UUID(), words: parsed.words)] }
        let whole = await item(request, words: parsed.words)
        guard case .food(let phrase, let place, let time) = request, case .needs(.carbohydrate) = whole.resolution else { return [whole] }
        let parts = phrase.components(separatedBy: " and ")
        guard parts.count > 1 else { return [whole] }
        var items: [Item] = []
        for part in parts {
            items.append(await item(.food(phrase: part, place: place, time: time), words: part))
        }
        return items
    }

    /// A time that cannot be the record's is set aside, so that the other values still fill the form.
    private func item(_ said: SpokenRequest, words: String) async -> Item {
        // A dose that lacks its units has its kind all the same: the one said, or the switch's (1.5).
        var request = said
        if case .dose(let units, let kind, let time) = said { request = .dose(units: units, kind: resolver.kind(said: kind), time: time) }
        let resolution = await resolver.resolve(request)
        guard case .needs(.time(let said)) = resolution else {
            return Item(id: UUID(), request: request, resolution: resolution, words: words, time: resolver.time(of: request))
        }
        let timeless = request.withoutTime
        return Item(id: UUID(), request: timeless, resolution: await resolver.resolve(timeless), words: words, timeNotTaken: said)
    }
}

private extension SpokenRequest {
    nonisolated var withoutTime: SpokenRequest {
        switch self {
        case .dose(let units, let kind, _): .dose(units: units, kind: kind, time: nil)
        case .food(let phrase, let place, _): .food(phrase: phrase, place: place, time: nil)
        case .carbohydrate(let grams, let name, _): .carbohydrate(grams: grams, name: name, time: nil)
        case .glucose(let value, _): .glucose(value: value, time: nil)
        case .activity(let kind, let minutes, _): .activity(kind: kind, minutes: minutes, time: nil)
        }
    }
}
