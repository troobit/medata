import Estimation
import Foundation
import Platform
import Records

/// One online source of figures. A further source is a further conformer, added to the list the
/// lookup service is given; no other source changes (lookup 3.3).
public protocol OnlineFoodSource: Sendable {
    /// Foods whose name holds the words; with a place, only that place's own. Empty on any failure,
    /// and where the source is not set up.
    func foods(named words: [String], place: [String]?) async -> [OnlineFood]
}

/// A food as an online source gives it.
public struct OnlineFood: Sendable, Equatable {
    public var name: String
    /// Its kind, name and page.
    public var source: FoodSource
    /// Carbohydrate.
    public var figure: NutrientFigure
    public var protein: NutrientFigure?
    public var fat: NutrientFigure?
    /// The serving the source states, in grams.
    public var servingGrams: Double?

    public init(
        name: String, source: FoodSource, figure: NutrientFigure, protein: NutrientFigure? = nil,
        fat: NutrientFigure? = nil, servingGrams: Double? = nil
    ) {
        self.name = name
        self.source = source
        self.figure = figure
        self.protein = protein
        self.fat = fat
        self.servingGrams = servingGrams
    }
}

/// Finds where the phone is, for a lookup whose asker named no place (lookup 4.2).
public protocol PlaceFinding: Sendable {
    /// The shop, café or pub the phone is at, or nil.
    func place() async -> String?
}

/// The one implementation of `FoodLookingUp` (lookup design, The service). For each food it takes the
/// matches of the first step that has any: quick adds, the place's own published figures, the food
/// database, any published figure online, and last a model's own estimate (3.1, 2.2).
public struct FoodLookupService: FoodLookingUp {
    private let quickAdds: QuickAddSource
    private let database: DatabaseSource
    private let settings: LookupSettings.Store
    private let online: [any OnlineFoodSource]
    private let places: (any PlaceFinding)?
    private let limit: Duration
    private let clock: any Clock<Duration>
    private let now: @Sendable () -> Date
    var log = Log(category: "lookup")

    /// `online` is in the order its answers are preferred: the databases, then the model.
    public init(
        presets: Presets, index: FoodIndex, settings: LookupSettings.Store,
        online: [any OnlineFoodSource], places: (any PlaceFinding)?,
        limit: Duration = .seconds(8), clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        quickAdds = QuickAddSource(presets: presets)
        database = DatabaseSource(index: index)
        self.settings = settings
        self.online = online
        self.places = places
        self.limit = limit
        self.clock = clock
        self.now = now
    }

    public func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        let start = ContinuousClock.now
        let read = now()
        let settings = settings.read()
        let phone = questions.map { question in
            let words = FoodIndex.words(question.food)
            let quickAdds = quickAdds.matches(question)
            return Phone(
                asked: question.amount, words: words, quickAdds: quickAdds,
                database: quickAdds.isEmpty ? database.matches(question) : []
            )
        }
        let replies = settings.online
            ? await replies(for: phone, at: place, useLocation: settings.useLocation)
            : Replies()
        let answers = phone.indices.map { answer(for: phone[$0], number: $0, from: replies, read: read) }
        log.info(
            "lookup", .ms(since: start), .named("questions", .count(questions.count)),
            .named("online", .count(settings.online ? 1 : 0)), .named("timed_out", .count(replies.timedOut ? 1 : 0))
        )
        return answers
    }

    /// What the phone's sources hold for one question, worked out before anything is waited for.
    private struct Phone {
        var asked: FoodAmount?
        var words: [String]
        var quickAdds: [FoodMatch]
        /// Empty, and not looked in, where a quick add answers.
        var database: [FoodMatch]
    }

    private struct Request: Hashable, Sendable {
        var question: Int
        var source: Int
        var atPlace: Bool
    }

    /// What the online sources had returned when the lookup stopped waiting.
    private struct Replies {
        var foods: [Request: [OnlineFood]] = [:]
        var timedOut = false
    }

    private enum Event: Sendable {
        case place(String?)
        case foods(Request, [OnlineFood])
        case timedOut
    }

    /// Asks every online source at once, for the questions it can change the answer of, and waits no
    /// longer than the limit for all of it, the place search included (3.2). What has not answered by
    /// then is cancelled and not waited for, whether or not it stops.
    private func replies(for phone: [Phone], at named: String?, useLocation: Bool) async -> Replies {
        let (events, sink) = AsyncStream.makeStream(of: Event.self)
        var tasks: [Task<Void, Never>] = []
        var waiting = 0
        defer { tasks.forEach { $0.cancel() } }

        func start(_ event: @escaping @Sendable () async -> Event) {
            waiting += 1
            tasks.append(Task { sink.yield(await event()) })
        }
        func ask(_ questions: [Int], at place: [String]?) {
            for question in questions {
                for (number, source) in online.enumerated() {
                    let request = Request(question: question, source: number, atPlace: place != nil)
                    let words = phone[question].words
                    start { .foods(request, await source.foods(named: words, place: place)) }
                }
            }
        }
        func ask(at place: String?, about questions: [Int]) {
            let words = place.map(FoodIndex.words) ?? []
            if !words.isEmpty { ask(questions, at: words) }
        }

        // A place's own figures come before the database; other published figures after it.
        let unmatched = phone.indices.filter { !phone[$0].words.isEmpty && phone[$0].quickAdds.isEmpty }
        ask(unmatched.filter { phone[$0].database.isEmpty }, at: nil)
        if let named {
            ask(at: named, about: unmatched)
        } else if useLocation, let places, !unmatched.isEmpty {
            start { .place(await places.place()) }
        }

        var replies = Replies()
        guard waiting > 0 else { return replies }
        let (clock, limit) = (clock, limit)
        tasks.append(Task {
            do {
                try await clock.sleep(for: limit)
                sink.yield(.timedOut)
            } catch {}
        })
        for await event in events {
            switch event {
            case .place(let found):
                ask(at: found, about: unmatched)
            case .foods(let request, let foods):
                replies.foods[request] = foods
            case .timedOut:
                replies.timedOut = true
                return replies
            }
            waiting -= 1
            if waiting == 0 { break }
        }
        return replies
    }

    private func answer(for phone: Phone, number: Int, from replies: Replies, read: Date) -> FoodAnswer {
        guard !phone.words.isEmpty else { return .none }
        var estimates: [FoodMatch] = []
        /// The first source, in the list's order, with a published figure. A model's estimate is set aside.
        func published(atPlace: Bool) -> [FoodMatch] {
            for source in online.indices {
                let foods = replies.foods[Request(question: number, source: source, atPlace: atPlace)] ?? []
                if estimates.isEmpty {
                    estimates = foods.filter { $0.source.kind == .estimate }.map { match($0, asked: phone.asked) }
                }
                let published = foods.filter { $0.source.kind != .estimate }
                if !published.isEmpty { return published.map { match($0, asked: phone.asked) } }
            }
            return []
        }
        var matches = phone.quickAdds
        if matches.isEmpty { matches = published(atPlace: true) }
        if matches.isEmpty { matches = phone.database }
        if matches.isEmpty { matches = published(atPlace: false) }
        if matches.isEmpty { matches = estimates }
        return Self.choose(matches.map { Self.stamped($0, read: read) })
    }

    /// An online food as a match: its figures as given, the source's serving as the usual serving.
    private func match(_ food: OnlineFood, asked: FoodAmount?) -> FoodMatch {
        let weight = food.servingGrams.flatMap { $0 > 0 ? $0 : nil }
        var matched: MatchedAmount?
        switch food.figure {
        case .per100Grams:
            matched = amount(asked, usual: weight.map { Sourced(value: $0, source: food.source.name) })
            if matched?.source != nil { matched?.source = food.source }
        case .perServing:
            // A figure for a serving can only be multiplied by a number of servings: a weight or a
            // named unit leaves the amount missing.
            let servings: Double? = switch asked {
            case nil: 1
            case .count(let count, of: nil) where count > 0: count
            case .grams, .count: nil
            }
            if let servings {
                let grams = weight.map { $0 * servings }
                matched = MatchedAmount(servings: servings, grams: grams, isStated: asked != nil, source: food.source)
            }
        }
        return FoodMatch(
            food: food.name, figure: food.figure, protein: food.protein, fat: food.fat, source: food.source, amount: matched
        )
    }

    private static func stamped(_ match: FoodMatch, read: Date) -> FoodMatch {
        var match = match
        match.source.read = read
        match.amount?.source?.read = read
        return match
    }

    /// One match, or all of them for the user to choose from where their carbohydrate differs by more
    /// than 10 g before rounding, or any has its amount missing (2.4).
    private static func choose(_ matches: [FoodMatch]) -> FoodAnswer {
        guard let first = matches.first else { return .none }
        if matches.count == 1 { return .match(first) }
        let figures = matches.compactMap(\.carbohydrate)
        guard figures.count == matches.count, let least = figures.min(), let most = figures.max(),
              // Grams worked out in binary can be a hair over 10 g apart where the figures are 10 g apart.
              most - least <= 10 + 1e-9
        else { return .choice(matches) }
        return .match(first)
    }
}
