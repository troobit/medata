@testable import Medata
import Testing
import Voice

/// The steps of Voice settings name the actions and values of the description (voice 10.2, 10.4).
@MainActor
struct VoiceShortcutTests {
    @Test(arguments: zip(VoiceShortcut.allCases, ["dose", "food", "glucose"]))
    func theActionAndTheValueAreTheDescriptions(shortcut: VoiceShortcut, request: String) throws {
        let described = try #require(RequestCatalogue.bundled.described(request))
        #expect(shortcut.action == described.title)
        #expect(described.values.contains { $0.required && $0.name == shortcut.value.lowercased() })
    }
}
