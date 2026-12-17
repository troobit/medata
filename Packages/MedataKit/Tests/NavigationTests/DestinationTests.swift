import Foundation
import Testing

@testable import Navigation

@Suite struct DestinationTests {
    @Test(arguments: [
        ("medata://capture", Destination.capture),
        ("medata://entry/carbohydrate", .entry(.intake)),
        ("medata://entry/insulin", .entry(.insulin)),
        ("medata://entry/glucose", .entry(.glucose)),
        ("medata://entry/activity", .entry(.activity)),
        ("medata://graph", .graph)
    ])
    func theSixLinksParse(link: String, destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
    }

    @Test(arguments: [
        "medata://entry/intake",
        "medata://entry",
        "medata://entry/",
        "medata://entry/unknown",
        "medata://settings",
        "medata://",
        "https://capture"
    ])
    func otherLinksGiveNil(link: String) throws {
        #expect(Destination(url: try #require(URL(string: link))) == nil)
    }

    @Test(arguments: [
        ("medata://capture/extra", Destination.capture),
        ("medata://capture?grams=40", .capture),
        ("medata://entry/insulin/12", .entry(.insulin)),
        ("medata://entry/insulin?units=12", .entry(.insulin)),
        ("medata://entry/carbohydrate/40?save=1", .entry(.intake)),
        ("medata://graph/2026-12-01?range=week", .graph)
    ])
    func extraPathComponentsAndQueryItemsChangeNothing(link: String, destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
    }
}
