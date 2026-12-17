import Testing

@testable import Navigation

/// SplitMix64: the same seed gives the same sequence on every run.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum RouterStep {
    case open(Destination), select(AppTab), present(String), setHoldsWork(Bool, Surface), dismissTop

    static func random(for surfaces: [Surface], using generator: inout SeededGenerator) -> RouterStep {
        let destinations: [Destination] = [
            .capture, .graph, .entry(.intake), .entry(.carbohydrate), .entry(.insulin), .entry(.glucose),
            .entry(.activity)
        ]
        let tabs: [AppTab] = [.home, .graph, .records, .settings]
        switch Int.random(in: 0..<10, using: &generator) {
        case 0...3: return .open(destinations.randomElement(using: &generator) ?? .capture)
        case 4: return .select(tabs.randomElement(using: &generator) ?? .home)
        case 5: return .present(["ChangeFood", "Working"].randomElement(using: &generator) ?? "Working")
        case 6...7:
            // Now and then a surface that may not be presented.
            let surface = surfaces.randomElement(using: &generator) ?? .capture
            return .setHoldsWork(Bool.random(using: &generator), surface)
        default: return .dismissTop
        }
    }
}

@MainActor @Suite struct AppRouterPropertyTests {
    @Test(arguments: 0..<300)
    func rulesHoldAfterEveryStep(seed: UInt64) {
        var generator = SeededGenerator(state: seed)
        let router = AppRouter()
        // The test's own account of what the router should be keeping.
        var holding: [Surface] = []
        var deferred: Destination?

        for _ in 0..<200 {
            let step = RouterStep.random(for: router.surfaces, using: &generator)
            let before = (tab: router.tab, surfaces: router.surfaces, dismissing: router.dismissing)

            switch step {
            case .open(let destination):
                router.open(destination)
                if !before.surfaces.isEmpty {
                    // `open` never removes a surface, and asks none to close while any holds work.
                    #expect(router.surfaces == before.surfaces)
                    if !holding.isEmpty { #expect(router.dismissing == before.dismissing) }
                    if !before.surfaces.contains(where: { $0 == destination.surface }) { deferred = destination }
                }
            case .select(let tab):
                router.select(tab)
                #expect(router.surfaces == before.surfaces)
            case .present(let name):
                router.present(pageSheet: name)
                #expect(router.surfaces.starts(with: before.surfaces))
            case .setHoldsWork(let holds, let surface):
                router.setHoldsWork(holds, for: surface)
                #expect(router.surfaces == before.surfaces)
                holding.removeAll { $0 == surface }
                if holds, before.surfaces.contains(surface) { holding.append(surface) }
            case .dismissTop:
                guard let top = before.surfaces.last else { continue }
                router.didDismiss(top)
                holding.removeAll { $0 == top }
                // Exactly the top surface has gone, unless the deferred destination took the empty place.
                if before.surfaces.count > 1 {
                    #expect(router.surfaces == Array(before.surfaces.dropLast()))
                } else if let destination = deferred {
                    // The most recently deferred destination opens when the last surface closes.
                    #expect(router.surfaces == [destination.surface].compactMap { $0 })
                    if destination == .graph { #expect(router.tab == .graph) }
                    deferred = nil
                } else {
                    #expect(router.surfaces.isEmpty)
                }
            }

            let rootSurfaces = router.surfaces.filter { surface in
                if case .pageSheet = surface { false } else { true }
            }
            #expect(rootSurfaces.count <= 1, "capture and entry are never presented together")
            if case .select = step {} else {
                #expect(router.tab == before.tab || router.tab == .graph, "only a Graph link changes the tab")
            }
        }
    }
}
