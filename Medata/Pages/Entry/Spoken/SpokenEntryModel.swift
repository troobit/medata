import FoodLookup
import Foundation
import Navigation
import Records
import Voice

/// A sentence dictated on the entry sheet: hearing it, and what it was understood as (voice section 6).
/// It writes nothing; the forms open on its items and save them.
@Observable
final class SpokenEntryModel {
    /// The silence after which a sentence is taken as finished (Q21).
    static let pause: Duration = .seconds(2)

    enum State: Equatable {
        case idle
        /// The words so far.
        case listening(heard: String)
        case resolving(heard: String)
        case understood(heard: String, items: [Item])
    }

    /// One record of the sentence, or words that are none.
    nonisolated struct Item: Identifiable, Equatable {
        let id = UUID()
        /// What was said, with the kind the switch gives where none was. Nil where the words are no request.
        var request: SpokenRequest?
        /// What `request` came to, its time apart; nil with it.
        var resolution: Resolution?
        /// The part of the sentence this item came from.
        var words: String
        /// The whole sentence, as heard.
        var sentence: String
        /// The time said, read as the sentence was heard.
        var time: Date?
        /// The words of a time that could not be taken: not understood, or later than now (4.3).
        var unreadTime: String?
        /// `whichFood` or `whichQuickAdd`, kept once answered so that another can still be chosen.
        var question: Missing?
        /// The answer to `question`.
        var chosen: VoiceResolver.Choice?
    }

    private(set) var state: State = .idle
    /// Its own state tells whether it is listening, preparing to or cannot.
    let dictation: Dictation

    @ObservationIgnored private let parser: SentenceParser
    @ObservationIgnored private let resolver: VoiceResolver
    /// Given each item that was not saved, once the user has left it.
    @ObservationIgnored private let left: (Item) -> Void
    @ObservationIgnored private var saved: Set<UUID> = []
    /// The last choice asked for each item. An earlier one that comes back later changes nothing.
    @ObservationIgnored private var choosing: [UUID: VoiceResolver.Choice] = [:]
    @ObservationIgnored private var hearing: Task<Void, Never>?

    init(dictation: Dictation, parser: SentenceParser = SentenceParser(), resolver: VoiceResolver, left: @escaping (Item) -> Void = { _ in }) {
        self.dictation = dictation
        self.parser = parser
        self.resolver = resolver
        self.left = left
    }

    /// What the last sentence was understood as; empty while another is heard.
    var items: [Item] {
        if case .understood(_, let items) = state { items } else { [] }
    }

    /// Starts listening, or stops and understands what was heard.
    func toggle() {
        switch (dictation.state, state) {
        case (.listening, _): Task { await dictation.finish() }
        default: listen()
        }
    }

    /// Starts listening, unless it already is or cannot. A launcher opens its destination twice, and the
    /// second must not stop what the first started.
    func listen() {
        switch (dictation.state, state) {
        case (.idle, .idle), (.idle, .understood): start()
        default: break
        }
    }

    /// Takes the answer to an item's question, or another amount of its food. Gives the item as it then
    /// is, for its form; nil where a later choice has taken this one's place.
    @discardableResult
    func choose(_ choice: VoiceResolver.Choice, for id: UUID) async -> Item? {
        guard let request = items.first(where: { $0.id == id })?.request else { return nil }
        choosing[id] = choice
        let resolution = await resolver.resolve(request.untimed, choosing: choice)
        guard choosing[id] == choice, case .understood(let heard, var items) = state, let index = items.firstIndex(where: { $0.id == id })
        else { return nil }
        items[index].take(resolution, for: choice)
        state = .understood(heard: heard, items: items)
        return items[index]
    }

    /// The item's record is stored.
    func didSave(_ id: UUID) {
        saved.insert(id)
    }

    /// Drops the sentence, as the user goes on without it.
    func clear() {
        guard case .understood = state else { return }
        leave(items)
        state = .idle
    }

    /// Closes the microphone and drops the sentence, as the sheet closes.
    func close() {
        hearing?.cancel()
        dictation.cancel()
        clear()
    }

    // MARK: Private

    private func start() {
        let before = state
        state = .listening(heard: "")
        dictation.start(pause: Self.pause) { [weak self] piece in
            guard let self, case .listening(var heard) = state else { return }
            heard.append(heard: piece)
            state = .listening(heard: heard)
        }
        hearing = Task {
            await dictation.ended()
            guard !Task.isCancelled, case .listening(let heard) = state else { return }
            await understand(heard, after: before)
        }
    }

    /// Where nothing was heard, the sheet is as it was before.
    private func understand(_ heard: String, after before: State) async {
        guard heard.contains(where: { !$0.isWhitespace }) else {
            state = before
            return
        }
        state = .resolving(heard: heard)
        var items: [Item] = []
        for parsed in parser.parse(heard) {
            items += await self.items(of: parsed, in: heard)
        }
        guard !Task.isCancelled else { return }
        if case .understood(_, let earlier) = before { leave(earlier) }
        state = .understood(heard: heard, items: items)
    }

    /// `fish and chips` is looked up whole, and its foods one by one where nothing has the whole.
    private func items(of parsed: SentenceParser.Parsed, in sentence: String) async -> [Item] {
        let whole = await item(parsed, in: sentence)
        guard case .needs(.carbohydrate) = whole.resolution, !parsed.parts.isEmpty else { return [whole] }
        var items: [Item] = []
        for part in parsed.parts {
            items.append(await item(part, in: sentence))
        }
        return items
    }

    /// The time is read here and once, so that neither a question nor the minutes spent on the sheet move
    /// `twenty minutes ago`, and one not understood hides nothing else that was said.
    private func item(_ parsed: SentenceParser.Parsed, in sentence: String) async -> Item {
        var item = Item(words: parsed.words, sentence: sentence)
        guard var request = parsed.request else { return item }
        if case .dose(let units, let kind, let time) = request {
            request = .dose(units: units, kind: resolver.kind(kind), time: time)
        }
        item.request = request
        item.time = resolver.time(of: request)
        item.unreadTime = item.time == nil ? request.saidTime : nil
        item.take(await resolver.resolve(request.untimed), for: nil)
        return item
    }

    private func leave(_ items: [Item]) {
        items.filter { $0.request != nil && !saved.contains($0.id) }.forEach(left)
    }
}

nonisolated extension SpokenEntryModel.Item {
    fileprivate mutating func take(_ resolution: Resolution, for choice: VoiceResolver.Choice?) {
        self.resolution = resolution
        switch (resolution, choice) {
        case (.needs(let missing), _) where missing.isChoice: (question, chosen) = (missing, nil)
        case (_, .food), (_, .quickAdd): chosen = choice
        default: break
        }
    }

    /// The mode its record belongs to; nil where the words are no request.
    var mode: EntryMode? {
        switch request {
        case .dose: .insulin
        case .food, .carbohydrate: .carbohydrate
        case .glucose: .glucose
        case .activity: .activity
        case nil: nil
        }
    }

    /// The intake with the figures found. One whose figures are still to be typed has its name and
    /// words, and 0 g, which the form replaces with what was typed.
    var intake: SpokenIntake? {
        if case .complete(.intake(let intake)) = resolution { return intake }
        switch request {
        case .food(let phrase, _, _):
            let name = match?.food ?? FoodPhrase.parse(phrase).question.food
            return SpokenIntake(carbs: 0, name: name.isEmpty ? nil : name, spoken: phrase)
        case .carbohydrate(_, let name, _):
            return SpokenIntake(carbs: 0, name: name)
        default:
            return nil
        }
    }

    /// Whether the carbohydrate can only be typed.
    var lacksFigure: Bool {
        if case .needs(.carbohydrate) = resolution { true } else { false }
    }

    /// The food a source gave, also where its amount is still missing.
    var match: FoodMatch? {
        switch resolution {
        case .complete(.intake(let intake)): intake.match
        case .needs(.amount(let match)): match
        default: nil
        }
    }
}

nonisolated private extension Missing {
    var isChoice: Bool {
        switch self {
        case .whichFood, .whichQuickAdd: true
        default: false
        }
    }
}
