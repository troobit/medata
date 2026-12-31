import Estimation
import Foundation
import GRDB
import Platform
import Records

/// One online source of figures. A further source is a further conformer, added to the list the app gives the
/// service; no other source changes (3.3).
public protocol OnlineFoodSource: Sendable {
    /// Foods whose name holds the words, compared by `FoodIndex.words`; with a place, only that place's own.
    /// The words of both are as the user said them. Empty on any failure, and where the source is not set up.
    func foods(named words: [String], place: [String]?) async -> [OnlineFood]
}

/// One food an online source has.
public struct OnlineFood: Sendable, Equatable {
    public var name: String
    /// Where its figures were published, with the page they were read from (2.2).
    public var source: FoodSource
    /// Carbohydrate.
    public var figure: NutrientFigure
    /// Nil where the source gives none (2.6).
    public var protein: NutrientFigure?
    public var fat: NutrientFigure?
    /// The serving the source states, in grams.
    public var servingGrams: Double?

    public init(
        name: String, source: FoodSource, figure: NutrientFigure, protein: NutrientFigure? = nil, fat: NutrientFigure? = nil,
        servingGrams: Double? = nil
    ) {
        self.name = name
        self.source = source
        self.figure = figure
        self.protein = protein
        self.fat = fat
        self.servingGrams = servingGrams
    }
}

/// Finds where the phone is, for a lookup that names no place (4.2).
public protocol PlaceFinding: Sendable {
    /// The shop, café or pub the phone is at, or nil.
    func place() async -> String?
}

/// The one lookup, whichever part of Medata asks (1.2).
public struct FoodLookupService: FoodLookingUp {
    private let presets: Presets
    private let index: FoodIndex
    private let eventLog: EventLog
    private let reader: any DatabaseReader
    private let settings: LookupSettings.Store
    private let online: [any OnlineFoodSource]
    private let places: (any PlaceFinding)?
    private let clock: any Clock<Duration>
    private let now: @Sendable () -> Date
    private let log: Log

    /// `reader` is the database the user's earlier records are read from, through `eventLog`. `online` is in the order
    /// its answers are preferred: the databases, then the model.
    public init(
        presets: Presets, index: FoodIndex, eventLog: EventLog, reader: any DatabaseReader, settings: LookupSettings.Store,
        online: [any OnlineFoodSource], places: (any PlaceFinding)?,
        clock: any Clock<Duration> = ContinuousClock(),
        now: @escaping @Sendable () -> Date = Date.init, log: Log = Log(category: "lookup")
    ) {
        self.presets = presets
        self.index = index
        self.eventLog = eventLog
        self.reader = reader
        self.settings = settings
        self.online = online
        self.places = places
        self.clock = clock
        self.now = now
        self.log = log
    }

    public func answers(to questions: [FoodQuestion], at place: String?) async -> [FoodAnswer] {
        let start = ContinuousClock.now
        let read = now()
        let settings = settings.read()
        let quickAdds = QuickAddSource(presets: presets)
        let database = DatabaseSource(index: index)
        var asked = questions.map { Call.Asked(question: $0, own: quickAdds.matches($0), foods: database.matches($0)) }
        await recall(&asked, at: place, from: EarlierSource(log: eventLog, database: database))
        var call = Call(
            questions: asked,
            sources: settings.online ? online.count : 0
        )
        let timedOut = call.isWaiting ? await ask(&call, at: place, settings: settings) : false
        let answers = questions.indices.map { Self.answer((call.matches(for: $0) ?? []).map { $0.read(at: read) }) }
        log.info(
            "lookup", .ms(since: start), .named("questions", .count(questions.count)), .named("online", .count(settings.online ? 1 : 0)),
            .named("timed_out", .count(timedOut ? 1 : 0))
        )
        return answers
    }

    /// Gives each question no quick add answers its answer from the user's earlier records (3.4). Where they cannot be
    /// read the lookup goes on without them.
    private func recall(_ asked: inout [Call.Asked], at place: String?, from earlier: EarlierSource) async {
        let open = asked.indices.filter { asked[$0].own.isEmpty && !asked[$0].question.asked.isEmpty }
        guard !open.isEmpty else { return }
        let questions = open.map { asked[$0].question }
        do {
            let found = try await reader.read { db in try questions.map { try earlier.match($0, at: place, in: db) } }
            for (index, match) in zip(open, found) { asked[index].own = match.map { [$0] } ?? [] }
        } catch {
            log.error("earlier_records_failed", .code("\((error as NSError).domain).\((error as NSError).code)"))
        }
    }

    /// One answer from the matches of the source that has the food (2.4).
    private static func answer(_ matches: [FoodMatch]) -> FoodAnswer {
        guard let first = matches.first else { return .none }
        let carbohydrate = matches.compactMap(\.carbohydrate)
        let agree = carbohydrate.count == matches.count && (carbohydrate.max() ?? 0) - (carbohydrate.min() ?? 0) <= 10
        return matches.count == 1 || agree ? .match(first) : .choice(matches)
    }

    /// Asks the online sources, all at once, until every question has its answer or the wait set passes, and says
    /// whether it passed. What has not answered is then cancelled and not waited for, whether or not it stops.
    private func ask(_ call: inout Call, at named: String?, settings: LookupSettings) async -> Bool {
        enum Event: Sendable {
            case place(String?), foods(Call.Request, [OnlineFood]), limit
        }
        let (events, continuation) = AsyncStream<Event>.makeStream()
        var tasks = [Task { [clock] in
            if (try? await clock.sleep(for: .seconds(settings.wait))) != nil { continuation.yield(.limit) }
        }]
        defer {
            tasks.forEach { $0.cancel() }
            call.isClosed = true
        }
        func send(at place: String?) {
            tasks += call.requests(atPlace: place != nil).map { request in
                let (source, words) = (online[request.source], Self.words(call.questions[request.question].question.food))
                return Task { continuation.yield(.foods(request, await source.foods(named: words, place: place.map(Self.words)))) }
            }
        }

        send(at: nil)
        if let named, Self.isName(named) {
            send(at: named)
        } else if settings.useLocation, let places {
            tasks.append(Task { continuation.yield(.place(await places.place())) })
        } else {
            call.hasPlace = false
        }
        var arriving = events.makeAsyncIterator()
        while call.isWaiting, let event = await arriving.next() {
            switch event {
            case .place(let found):
                if let found, Self.isName(found) { send(at: found) } else { call.hasPlace = false }
            case .foods(let request, let foods):
                call.replies[request] = foods
            case .limit:
                return true
            }
        }
        return false
    }

    /// As the user said them: a source searches with these, since `FoodIndex.words` are for comparing (`py` for `pie`).
    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func isName(_ place: String) -> Bool {
        !FoodIndex.words(place).isEmpty
    }
}

/// One call: its questions with what the phone has for each, and what the online sources have replied so far.
private struct Call {
    struct Asked {
        var question: FoodQuestion
        /// Step 1: the user's quick adds, or their earlier record of the same words and place.
        var own: [FoodMatch]
        var foods: [FoodMatch]
    }

    struct Request: Hashable {
        var question: Int
        var source: Int
        var atPlace: Bool
    }

    let questions: [Asked]
    /// How many online sources are asked, none while the switch is off.
    let sources: Int
    /// False once it is known that there is none.
    var hasPlace = true
    var replies: [Request: [OnlineFood]] = [:]
    /// Nothing more is waited for: a source that has not replied has no foods.
    var isClosed = false

    /// Whether a reply still to come can change an answer.
    var isWaiting: Bool { questions.indices.contains { matches(for: $0) == nil } }

    /// The requests that can change an answer: about a place where nothing of the user's own has the food, and about
    /// anywhere where the food database lacks it too.
    func requests(atPlace: Bool) -> [Request] {
        questions.indices.filter { index in
            let asked = questions[index]
            return asked.own.isEmpty && (atPlace || asked.foods.isEmpty) && !FoodIndex.words(asked.question.food).isEmpty
        }.flatMap { question in (0..<sources).map { Request(question: question, source: $0, atPlace: atPlace) } }
    }

    /// The matches of the first step that has the food (3.1), or nil while a reply that comes before them is awaited.
    func matches(for index: Int) -> [FoodMatch]? {
        let asked = questions[index]
        if !asked.own.isEmpty || FoodIndex.words(asked.question.food).isEmpty { return asked.own }
        guard let atPlace = published(index, atPlace: true) else { return nil }
        if !atPlace.isEmpty { return atPlace }
        if !asked.foods.isEmpty { return asked.foods }
        guard let anywhere = published(index, atPlace: false) else { return nil }
        if !anywhere.isEmpty { return anywhere }
        // Every source has replied and none has a published figure, so a model's own estimate is given (2.2).
        let requests = [true, false].flatMap { atPlace in (0..<sources).map { Request(question: index, source: $0, atPlace: atPlace) } }
        return matches(index, requests.lazy.compactMap { replies[$0] }.first { !$0.isEmpty } ?? [])
    }

    /// The foods of the first source, in the order of the list, that has one with a published figure.
    private func published(_ index: Int, atPlace: Bool) -> [FoodMatch]? {
        if atPlace && !hasPlace { return [] }
        for source in 0..<sources {
            guard let foods = replies[Request(question: index, source: source, atPlace: atPlace)] ?? (isClosed ? [] : nil) else { return nil }
            let published = foods.filter { $0.source.kind != .estimate }
            if !published.isEmpty { return matches(index, published) }
        }
        return []
    }

    private func matches(_ index: Int, _ foods: [OnlineFood]) -> [FoodMatch] {
        foods.map { $0.match(for: questions[index].question) }
    }
}

private extension FoodMatch {
    /// The match with the time its figures were looked up on both its sources (2.7). One from an earlier record keeps its own.
    func read(at time: Date) -> FoodMatch {
        var match = self
        match.source.read = source.read ?? time
        match.amount?.source?.read = amount?.source?.read ?? time
        return match
    }
}
