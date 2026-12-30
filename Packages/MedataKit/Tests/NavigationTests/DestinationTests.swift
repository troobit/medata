import Foundation
import Navigation
import Testing

struct DestinationTests {
    /// The links of 6.7 and what each opens.
    private static let links: [(String, Destination)] = [
        ("medata://capture", .capture),
        ("medata://entry/carbohydrate", .entry(.intake)),
        ("medata://entry/insulin", .entry(.insulin)),
        ("medata://entry/glucose", .entry(.glucose)),
        ("medata://entry/activity", .entry(.activity)),
        ("medata://graph", .graph),
        ("medata://speak", .speak),
        ("medata://records", .records),
    ]

    @Test(arguments: links)
    func linkParses(_ link: String, to destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
    }

    /// `url` is the link itself, with nothing added, and leads back to the destination.
    @Test(arguments: links)
    func destinationGivesItsLink(_ link: String, of destination: Destination) {
        #expect(destination.url.absoluteString == link)
        #expect(Destination(url: destination.url) == destination)
    }

    /// No link opens the amount form, so its link is carbohydrate mode's, which opens the preset list.
    @Test func theAmountFormGivesTheLinkToThePresetList() {
        #expect(Destination.entry(.carbohydrate).url.absoluteString == "medata://entry/carbohydrate")
        #expect(Destination(url: Destination.entry(.carbohydrate).url) == .entry(.intake))
    }

    @Test(arguments: [
        "medata://entry/intake",
        "medata://entry",
        "medata://entry/",
        "medata://entry/bolus",
        "medata://settings",
        "medata://home",
        "medata:capture",
        "https://capture",
        "other://entry/insulin",
    ])
    func linkIsRejected(_ link: String) throws {
        #expect(Destination(url: try #require(URL(string: link))) == nil)
    }

    @Test(arguments: [
        ("medata://capture/now?carbs=40", Destination.capture),
        ("medata://entry/carbohydrate/40?grams=40", .entry(.intake)),
        ("medata://entry/insulin/rapid/12?units=12", .entry(.insulin)),
        ("medata://entry/glucose/?value=5.4", .entry(.glucose)),
        ("medata://graph/day?range=week", .graph),
        ("medata://speak/dose?units=4", .speak),
        ("medata://entry/activity#run", .entry(.activity)),
    ])
    func extraPartsChangeNothing(_ link: String, to destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
    }
}
