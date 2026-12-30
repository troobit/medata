import Navigation
import Testing

/// Drives `AppRouter` with seeded random sequences and checks the design's invariants after every
/// step (platform design, Testing Strategy). A failure names the seed and step to replay.
@MainActor
struct AppRouterPropertyTests {
    static let stepsPerSequence = 300

    @Test(arguments: 0..<200)
    func invariantsHoldAfterEveryStep(seed: Int) {
        var random = SplitMix64(seed: UInt64(seed))
        let router = AppRouter()
        var holding: [Surface] = []         // surfaces last told they hold work, while presented
        var owed: Destination?              // the destination the router has deferred, if any

        for index in 0..<Self.stepsPerSequence {
            let step = Step.random(for: router, using: &random)
            let surfacesBefore = router.surfaces
            let dismissingBefore = router.dismissing
            let context = Comment(rawValue: "seed \(seed), step \(index): \(step)")

            switch step {
            case .open(let destination):
                step.apply(to: router)
                if destination == .speak, surfacesBefore.isEmpty || surfacesBefore.contains(.entry(.intake)) {
                    #expect(router.takeListens(), "speak opened and nothing listens; \(context)")
                }
                if surfacesBefore.isEmpty {
                    expectShown(destination, by: router, context)
                } else if let surface = destination.surface, surfacesBefore.contains(surface) {
                    // The surface already showing: nothing changes and nothing is owed.
                } else {
                    owed = destination
                    expectClosingTop(router, when: holding.isEmpty, context)
                }
                if !holding.isEmpty {
                    #expect(router.dismissing == dismissingBefore, "open asked a surface to close while one holds work; \(context)")
                }

            case .holdsWork(let holds, let surface):
                step.apply(to: router)
                holding.removeAll { $0 == surface }
                if holds { holding.append(surface) }

            case .didDismiss(let surface):
                step.apply(to: router)
                holding.removeAll { $0 == surface }
                if surfacesBefore.count > 1 {
                    #expect(router.surfaces == Array(surfacesBefore.dropLast()), context)
                    if owed != nil {
                        expectClosingTop(router, when: holding.isEmpty, context)
                    }
                } else if let destination = owed {
                    expectShown(destination, by: router, context)
                    #expect(router.takeListens() == (destination == .speak), context)
                    owed = nil
                } else {
                    #expect(router.surfaces.isEmpty, context)
                }

            case .select, .present:
                step.apply(to: router)
            }

            holding.removeAll { !router.surfaces.contains($0) }
            #expect(!router.listens || router.surfaces.contains(.entry(.intake)), "listens with no preset list showing; \(context)")

            // `AppTab` has no Capture case, so `tab` is never Capture by its type.
            #expect(router.surfaces.count { $0 == .capture || $0.isEntry } <= 1, "capture and entry at once; \(context)")
            if case .didDismiss = step {} else {
                #expect(router.surfaces.starts(with: surfacesBefore), "a surface was removed by \(step); \(context)")
            }
            if let dismissing = router.dismissing {
                #expect(router.surfaces.contains(dismissing), context)
                if dismissing != dismissingBefore {
                    #expect(holding.isEmpty, "a surface was asked to close while one holds work; \(context)")
                }
            }
        }
    }

    /// With a destination owed and no work held, the top surface is the one asked to close (6.11).
    private func expectClosingTop(_ router: AppRouter, when nothingHoldsWork: Bool, _ context: Comment) {
        if nothingHoldsWork {
            #expect(router.dismissing == router.surfaces.last, context)
        }
    }

    private func expectShown(_ destination: Destination, by router: AppRouter, _ context: Comment) {
        if let surface = destination.surface {
            #expect(router.surfaces == [surface], context)
        } else {
            #expect(router.tab == .graph, context)
            #expect(router.surfaces.isEmpty, context)
        }
    }
}

private enum Step: CustomStringConvertible {
    case open(Destination)
    case select(AppTab)
    case present(String)
    case holdsWork(Bool, Surface)
    case didDismiss(Surface)

    static let destinations: [Destination] = [
        .capture, .graph, .speak,
        .entry(.intake), .entry(.carbohydrate), .entry(.insulin), .entry(.glucose), .entry(.activity),
    ]
    static let tabs: [AppTab] = [.home, .graph, .records, .settings]
    static let pageSheets = ["GraphOptions", "ChangeFood", "DoseWorking"]

    /// A step that could happen next. Only the top surface closes, as only it can be dismissed.
    @MainActor
    static func random(for router: AppRouter, using random: inout SplitMix64) -> Step {
        let roll = Int.random(in: 0..<100, using: &random)
        if let top = router.surfaces.last, let surface = router.surfaces.randomElement(using: &random) {
            if roll < 25 { return .didDismiss(top) }
            if roll < 45 { return .holdsWork(Bool.random(using: &random), surface) }
        }
        switch roll % 4 {
        case 0: return .select(tabs.randomElement(using: &random)!)
        case 1: return .present(pageSheets.randomElement(using: &random)!)
        default: return .open(destinations.randomElement(using: &random)!)
        }
    }

    @MainActor
    func apply(to router: AppRouter) {
        switch self {
        case .open(let destination): router.open(destination)
        case .select(let tab): router.select(tab)
        case .present(let name): router.present(pageSheet: name)
        case .holdsWork(let holds, let surface): router.setHoldsWork(holds, for: surface)
        case .didDismiss(let surface): router.didDismiss(surface)
        }
    }

    var description: String {
        switch self {
        case .open(let destination): "open(\(destination))"
        case .select(let tab): "select(\(tab))"
        case .present(let name): "present(pageSheet: \(name))"
        case .holdsWork(let holds, let surface): "setHoldsWork(\(holds), for: \(surface))"
        case .didDismiss(let surface): "didDismiss(\(surface))"
        }
    }
}

private extension Destination {
    var surface: Surface? {
        switch self {
        case .capture: .capture
        case .entry(let mode): .entry(mode)
        case .speak: .entry(.intake)
        case .graph: nil
        }
    }
}

private extension Surface {
    var isEntry: Bool {
        if case .entry = self { true } else { false }
    }
}

/// SplitMix64: a small seeded generator, so a failing sequence can be replayed from its seed.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
