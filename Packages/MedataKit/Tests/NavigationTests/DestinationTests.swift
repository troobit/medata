import Foundation
import Navigation
import Testing

struct DestinationTests {
    @Test(arguments: [
        ("medata://capture", Destination.capture),
        ("medata://entry/carbohydrate", .entry(.intake)),
        ("medata://entry/insulin", .entry(.insulin)),
        ("medata://entry/glucose", .entry(.glucose)),
        ("medata://entry/activity", .entry(.activity)),
        ("medata://graph", .graph),
    ])
    func linkParses(_ link: String, to destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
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
        ("medata://entry/activity#run", .entry(.activity)),
    ])
    func extraPartsChangeNothing(_ link: String, to destination: Destination) throws {
        #expect(Destination(url: try #require(URL(string: link))) == destination)
    }
}
