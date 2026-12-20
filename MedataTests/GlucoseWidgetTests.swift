import Foundation
import LibreLinkUp
import Platform
import SwiftUI
import Synchronization
import Testing
import Tokens
import WidgetKit
import WidgetShared

// The glucose widgets (glucose 9.4, 9.5, 11.1–11.7). `MedataWidgets` is compiled into this bundle
// without its `@main`, so its types are this module's.

// MARK: - The timeline

/// The timeline build, over a temporary container, credentials in memory and a stub transport.
final class GlucoseTimelineTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "GlucoseTimelineTests-\(UUID())", directoryHint: .isDirectory)
    private let transport = StubTransport()
    private let credentials = RecordingCredentials()
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private let target = TargetRange(lower: 3.9, upper: 10.0)
    private let lines = LogLines()

    private var builder: GlucoseTimelineBuilder {
        GlucoseTimelineBuilder(directory: directory, client: LibreLinkUpClient(transport: transport), credentials: credentials, log: lines.log)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func withNoSnapshotTheEntryIsADashAndNothingIsFetched() async {
        let timeline = await builder.build(now: now, chart: false)

        #expect(timeline.entries == [.noReading(at: now)])
        #expect(timeline.entries[0].display.value == "—")
        #expect(timeline.reload == .atEnd)
        #expect(transport.requests.isEmpty)
        #expect(credentials.read.isEmpty)
    }

    @Test func aSnapshotOfAnotherVersionReadsAsNoReading() async throws {
        try snapshot(selected: false).write(to: directory)
        let file = directory.appending(path: SharedContainer.snapshot)
        let json = try String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: #""version":1"#, with: #""version":99"#)
        try json.write(to: file, atomically: true, encoding: .utf8)

        let timeline = await builder.build(now: now, chart: false)

        #expect(timeline.entries == [.noReading(at: now)])
    }

    /// With LibreLinkUp not the `cgm` connection, the widget shows the snapshot and sends nothing.
    @Test(arguments: [false, true])
    func withLibreLinkUpNotSelectedTheEntriesAreTheSnapshotsAndNothingIsFetched(chart: Bool) async throws {
        let snapshot = snapshot(selected: false)
        try snapshot.write(to: directory)

        let timeline = await builder.build(now: now, chart: chart)

        #expect(timeline.entries == entries(snapshot.points, chart: chart))
        #expect(timeline.reload == .atEnd)
        #expect(transport.requests.isEmpty)
        #expect(credentials.read.isEmpty)
    }

    /// One fetch: its points go to the widget-fetched file and are shown at once; the next build
    /// waits for the gate (11.5).
    @Test func withLibreLinkUpSelectedAFetchIsWrittenToTheFileAndMerged() async throws {
        let snapshot = snapshot(selected: true)
        try snapshot.write(to: directory)
        try session.save(to: credentials)
        credentials.forgetReads()
        let body = graph([(now.addingTimeInterval(-600), 126), (now.addingTimeInterval(-300), 135), (now.addingTimeInterval(-60), 144)])
        transport.reply(body)

        let timeline = await builder.build(now: now, chart: false)

        let fetched = try await LibreLinkUpClient(transport: StubTransport(replying: body)).graph(session)
        #expect(fetched.count == 3)
        #expect(WidgetFetchedStore(directory: directory).read() == fetched)
        #expect(timeline.entries == entries(snapshot.merged(with: fetched), chart: false))
        #expect(timeline.entries[0].display.time == now.addingTimeInterval(-60), "the fetched reading is current")
        #expect(timeline.reload == .after(now.addingTimeInterval(300)))
    }

    /// The widget reads the session alone and sends the fetcher's one request alone (11.5).
    @Test func theBuildReadsOnlyTheSessionAndSendsOnlyTheReadingsRequest() async throws {
        try snapshot(selected: true).write(to: directory)
        try session.save(to: credentials)
        credentials.forgetReads()
        transport.reply(graph([(now.addingTimeInterval(-60), 126)]))

        _ = await builder.build(now: now, chart: false)

        #expect(credentials.read == [.libreLinkUpSession])
        #expect(credentials.written == [.libreLinkUpSession], "only the test's own save")
        #expect(transport.requests.map(\.url) == [URL(string: "https://api-eu2.libreview.io/llu/connections/patient-1/graph")])
    }

    // MARK: Log lines (task 19)

    /// The day's count of widget fetches, and one request sent when the app and a widget claim
    /// together, are read on the phone from these lines.
    @Test func eachBuildLogsTheWidgetsClaimItsFetchAndTheBuild() async throws {
        try snapshot(selected: true).write(to: directory)
        try session.save(to: credentials)
        transport.reply(graph([(now.addingTimeInterval(-60), 126)]))

        _ = await builder.build(now: now, chart: false)
        _ = await builder.build(now: now.addingTimeInterval(60), chart: true)

        #expect(lines.info("gate_claim") == ["event=gate_claim code=widget flag=true", "event=gate_claim code=widget flag=false"])
        #expect(lines.info("librelinkup_fetch") == [
            "event=librelinkup_fetch code=widget code=fetched", "event=librelinkup_fetch code=widget code=refused",
        ])
        #expect(lines.info("widget_timeline_built").count == 2)
        lines.expectLogFieldsOnly()
    }

    @Test func aBuildWithNoSnapshotIsLoggedAndClaimsNothing() async {
        _ = await builder.build(now: now, chart: false)

        #expect(lines.info("widget_timeline_built").count == 1)
        #expect(lines.info("widget_timeline_built").first?.hasPrefix("event=widget_timeline_built ms=") == true)
        #expect(lines.info("gate_claim").isEmpty)
    }

    @Test func aRefusedFetchLeavesTheEntriesAsTheSnapshotGivesThem() async throws {
        let snapshot = snapshot(selected: true)
        try snapshot.write(to: directory)
        try session.save(to: credentials)
        #expect(RequestGate(directory: directory).claim(now: now.addingTimeInterval(-60)))

        let timeline = await builder.build(now: now, chart: false)

        #expect(transport.requests.isEmpty)
        #expect(timeline.entries == entries(snapshot.points, chart: false))
        #expect(timeline.reload == .after(now.addingTimeInterval(240)))
    }

    @Test(arguments: [401, 429, 500])
    func aFailedFetchLeavesTheEntriesAsTheSnapshotGivesThem(status: Int) async throws {
        let snapshot = snapshot(selected: true)
        try snapshot.write(to: directory)
        try session.save(to: credentials)
        transport.reply(Data(#"{"message":"no"}"#.utf8), status: status)

        let timeline = await builder.build(now: now, chart: false)

        #expect(transport.requests.count == 1, "no second request")
        #expect(timeline.entries == entries(snapshot.points, chart: false))
        #expect(WidgetFetchedStore(directory: directory).read().isEmpty)
    }

    /// With no session the slot is spent, nothing is sent, and the snapshot is shown.
    @Test func withNoSessionNothingIsSent() async throws {
        let snapshot = snapshot(selected: true)
        try snapshot.write(to: directory)

        let timeline = await builder.build(now: now, chart: false)

        #expect(transport.requests.isEmpty)
        #expect(timeline.entries == entries(snapshot.points, chart: false))
    }

    /// Readings a widget fetched before stay shown while it can get nothing newer, until the app
    /// has stored them (11.5).
    @Test func readingsFetchedAtAnEarlierBuildStayShownWhenTheNextFetchIsRefused() async throws {
        let snapshot = snapshot(selected: true)
        try snapshot.write(to: directory)
        try session.save(to: credentials)
        let earlier = [GlucosePoint(time: now.addingTimeInterval(-120), mmol: 8.0, provenance: .cgm, seq: nil)]
        try WidgetFetchedStore(directory: directory).write(earlier, deliveredThrough: snapshot.cgmDeliveredThrough)
        #expect(RequestGate(directory: directory).claim(now: now.addingTimeInterval(-60)))

        let timeline = await builder.build(now: now, chart: false)

        #expect(timeline.entries == entries(snapshot.merged(with: earlier), chart: false))
        #expect(timeline.entries[0].display.value == "8.0")
    }

    /// The chart's entries carry the `cgm` points of the 3 hours before each.
    @Test func theChartsEntriesCarryTheirPoints() async throws {
        try snapshot(selected: false).write(to: directory)

        let timeline = await builder.build(now: now, chart: true)

        #expect(timeline.entries[0].chart.count == 2)
        #expect(timeline.entries.count > 30, "an entry every 5 minutes for 3 hours")
    }

    // MARK: Fixtures

    /// Two `cgm` readings, 30 and 15 minutes ago, both delivered.
    private func snapshot(selected: Bool) -> GlucoseSnapshot {
        GlucoseSnapshot(
            points: [
                GlucosePoint(time: now.addingTimeInterval(-1_800), mmol: 5.5, provenance: .cgm, seq: 1),
                GlucosePoint(time: now.addingTimeInterval(-900), mmol: 6.0, provenance: .cgm, seq: 2),
            ],
            holdWindowMinutes: 15, target: target, libreLinkUpSelected: selected, cgmDeliveredThrough: now.addingTimeInterval(-900)
        )
    }

    private func entries(_ points: [GlucosePoint], chart: Bool) -> [GlucoseEntry] {
        TimelinePlan.entries(points: points, settings: TimelinePlan.Settings(holdWindowMinutes: 15, target: target), now: now, chart: chart)
            .map { GlucoseEntry(date: $0.date, display: $0.display, chart: $0.chart) }
    }

    private let session = LibreLinkUpSession(
        auth: LibreLinkUpAuth(token: "jwt-token", expires: nil, host: URL(string: "https://api-eu2.libreview.io")!, accountID: "account"),
        patientID: "patient-1"
    )

    /// A `graph` response holding `readings` as UTC times and mg/dL.
    private func graph(_ readings: [(Date, Double)]) -> Data {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "M/d/yyyy h:mm:ss a"
        let entries = readings.map { #"{"FactoryTimestamp":"\#(format.string(from: $0.0))","ValueInMgPerDl":\#($0.1)}"# }
        return Data(#"{"status":0,"data":{"graphData":[\#(entries.joined(separator: ","))]}}"#.utf8)
    }
}

/// The lines logged through `log`, in order.
private nonisolated final class LogLines: Sendable {
    private let recorded = Mutex<[(level: Log.Level, line: String)]>([])

    /// A `glucose` log whose lines are kept here as well as written to the system log.
    var log: Log {
        Log(category: "glucose") { level, line in
            self.recorded.withLock { $0.append((level, line)) }
        }
    }

    /// The lines of `event` logged at `info`, in order.
    func info(_ event: String) -> [String] {
        recorded.withLock { $0 }
            .filter { $0.level == .info && ($0.line == "event=\(event)" || $0.line.hasPrefix("event=\(event) ")) }
            .map(\.line)
    }

    /// Records an issue for each line that holds anything but an event and `count`, `ms`, `flag`
    /// and `code` fields (platform 2.5).
    func expectLogFieldsOnly(sourceLocation: SourceLocation = #_sourceLocation) {
        for line in recorded.withLock({ $0.map(\.line) }) {
            let fieldsOnly = line.wholeMatch(of: #/event=[a-z_]+( (count|ms)=-?[0-9]+| flag=(true|false)| code=[A-Za-z0-9_.]+)*/#) != nil
            #expect(fieldsOnly, "\(line)", sourceLocation: sourceLocation)
        }
    }
}

/// Records each request and answers with one reply.
private nonisolated final class StubTransport: LibreLinkUpTransport {
    private let state: Mutex<(requests: [URLRequest], status: Int, body: Data)>

    init(replying body: Data = Data(), status: Int = 200) {
        state = Mutex(([], status, body))
    }

    var requests: [URLRequest] {
        state.withLock { $0.requests }
    }

    func reply(_ body: Data, status: Int = 200) {
        state.withLock {
            $0.status = status
            $0.body = body
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (status, body) = state.withLock { state in
            state.requests.append(request)
            return (state.status, state.body)
        }
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badURL)
        }
        return (body, response)
    }
}

/// Credentials in memory that record which keys are read and written.
private nonisolated final class RecordingCredentials: CredentialStore {
    private let state = Mutex<(stored: [CredentialKey: String], read: [CredentialKey], written: [CredentialKey])>(([:], [], []))

    var read: [CredentialKey] {
        state.withLock { $0.read }
    }

    var written: [CredentialKey] {
        state.withLock { $0.written }
    }

    func forgetReads() {
        state.withLock { $0.read = [] }
    }

    func set(_ secret: String, for key: CredentialKey) throws {
        state.withLock {
            $0.stored[key] = secret
            $0.written.append(key)
        }
    }

    func get(_ key: CredentialKey) throws -> String? {
        state.withLock {
            $0.read.append(key)
            return $0.stored[key]
        }
    }

    func delete(_ key: CredentialKey) throws {
        state.withLock {
            $0.stored[key] = nil
            $0.written.append(key)
        }
    }
}

// MARK: - The layouts

/// The four layouts drawn in full-colour, accented and vibrant modes, with and without a reading
/// and a trend. Each is drawn at its size, at scale 2, in the dark appearance, with the buttons in
/// the plain style the widget sets.
@MainActor
struct GlucoseWidgetLayoutTests {
    private static let now = Date.now
    private static let range = TargetRange(lower: 3.9, upper: 10.0)
    /// 7.0 is above this range's upper bound, so high.
    private static let lowRange = TargetRange(lower: 3.0, upper: 6.1)
    private static let modes: [WidgetRenderingMode] = [.fullColor, .accented, .vibrant]

    // MARK: Colour (9.4, 9.5, 9.6)

    @Test(arguments: [(GlucoseStatus.low, Color.glucoseLow, 3.0), (.inRange, .glucoseInRange, 7.0), (.high, .glucoseHigh, 11.0)])
    func inFullColourTheValueTakesItsStatusToken(status: GlucoseStatus, token: Color, value: Double) throws {
        #expect(GlucoseWidgetValue.colour(status) == token)
        let display = Self.display(value, trend: nil, target: Self.range)
        #expect(display.status == status)

        let drawn = try pixels(of: GlucoseWidgetValue(display: display, renderingMode: .fullColor).font(.largeNumber))
        let expected = try pixels(of: Text(display.value).foregroundStyle(token).font(.largeNumber))
        #expect(drawn == expected)
    }

    /// `WidgetRenderingMode` is not `Sendable`, so the modes are a loop rather than arguments.
    @Test func inAnyOtherModeTheValueTakesNoColour() throws {
        let display = Self.display(7.0, trend: nil, target: Self.range)
        let plain = try pixels(of: Text(display.value).font(.largeNumber))
        for mode in [WidgetRenderingMode.accented, .vibrant] {
            let drawn = try pixels(of: GlucoseWidgetValue(display: display, renderingMode: mode).font(.largeNumber))
            #expect(drawn == plain, "\(mode)")
        }
    }

    /// The same value in range and high: only full colour tells them apart, and then by colour.
    @Test(arguments: GlucoseLayout.allCases)
    func onlyFullColourShowsTheStatusAndNothingIsAddedOtherwise(layout: GlucoseLayout) throws {
        let inRange = Self.entry(Self.display(7.0, trend: .steady, target: Self.range))
        let high = Self.entry(Self.display(7.0, trend: .steady, target: Self.lowRange))

        let fullInRange = try render(layout, inRange, mode: .fullColor)
        let fullHigh = try render(layout, high, mode: .fullColor)
        #expect(fullInRange != fullHigh)
        #expect(Self.hues(fullInRange).green > 20 && Self.hues(fullInRange).amber == 0)
        #expect(Self.hues(fullHigh).amber > 20 && Self.hues(fullHigh).green == 0)

        for mode in [WidgetRenderingMode.accented, .vibrant] {
            let drawn = try render(layout, inRange, mode: mode)
            let drawnHigh = try render(layout, high, mode: mode)
            #expect(drawn == drawnHigh, "\(mode)")
            #expect(Self.hues(drawn).green == 0 && Self.hues(drawn).amber == 0, "\(mode)")
        }
    }

    // MARK: The refresh control (11.6)

    /// Every layout carries one refresh control, with a reading or without; the small layout's
    /// three buttons are the others. Behind the fallback the layout carries none.
    @Test(arguments: GlucoseLayout.allCases)
    func everyLayoutCarriesTheRefreshControl(layout: GlucoseLayout) throws {
        let others = layout == .small ? 3 : 0
        for display in [Self.display(7.0, trend: .rising, target: Self.range), Self.noReading] {
            for mode in Self.modes {
                #expect(try buttons(in: layout, Self.entry(display), mode: mode, opensGraph: false) == others + 1)
                #expect(try buttons(in: layout, Self.entry(display), mode: mode, opensGraph: true) == others)
            }
        }
    }

    @Test func noFamilyFallsBackUntilThePhoneCheckSaysSo() {
        #expect(GlucoseLayout.allCases.allSatisfy { !$0.opensGraph })
        #expect(GlucoseLayoutView.graph == URL(string: "medata://graph"))
    }

    // MARK: What is drawn (11.1, 11.3, 11.7)

    /// With no reading, `—` alone, besides the buttons: the layout's ink is that of the dash.
    @Test(arguments: GlucoseLayout.allCases)
    func withNoReadingTheDashIsAlone(layout: GlucoseLayout) throws {
        for mode in Self.modes {
            let drawn = try ink(render(layout, Self.entry(Self.noReading), mode: mode, opensGraph: true))
            let dash = try ink(pixels(of: Text("—").font(layout.valueFont)))
            let expected = try dash + launchRowInk(layout)
            #expect(abs(drawn - expected) <= expected * 0.05, "\(mode): \(drawn) against \(expected)")
        }
    }

    /// With a reading and no trend, the value, the age and the provenance and nothing else.
    @Test(arguments: GlucoseLayout.allCases)
    func withAReadingTheValueAgeAndProvenanceAreAllThatIsDrawn(layout: GlucoseLayout) throws {
        let display = Self.display(7.0, trend: nil, target: Self.range)
        let time = try #require(display.time)
        let drawn = try ink(render(layout, Self.entry(display), mode: .vibrant, opensGraph: true))
        let value = try ink(pixels(of: Text("7.0").font(layout.valueFont)))
        let age = try ink(pixels(of: GlucoseLayoutView.age(time).font(layout.detailFont).foregroundStyle(Color.textSecondary)))
        let provenance = try ink(pixels(of: Text("cgm").font(layout.detailFont).foregroundStyle(Color.textSecondary)))
        let launchRow = try launchRowInk(layout)
        let expected = value + age + provenance + launchRow
        #expect(abs(drawn - expected) <= expected * 0.05, "\(drawn) against \(expected)")
    }

    /// A trend adds its arrow; with no trend there is none (8.6, 11.4).
    @Test(arguments: GlucoseLayout.allCases)
    func aTrendAddsItsArrow(layout: GlucoseLayout) throws {
        let without = try ink(render(layout, Self.entry(Self.display(7.0, trend: nil, target: Self.range)), mode: .vibrant, opensGraph: true))
        let with = try ink(render(layout, Self.entry(Self.display(7.0, trend: .falling, target: Self.range)), mode: .vibrant, opensGraph: true))
        #expect(with > without)
    }

    /// The chart layout draws the readings as a line; the others draw no chart.
    @Test func onlyTheChartLayoutDrawsTheReadings() throws {
        let display = Self.display(7.0, trend: nil, target: Self.range)
        let points = (0..<36).map { GlucosePoint(time: Self.now.addingTimeInterval(Double(-5 * 60 * $0)), mmol: 5 + Double($0 % 6), provenance: .cgm, seq: nil) }
        let withPoints = GlucoseEntry(date: Self.now, display: display, chart: points)
        for layout in GlucoseLayout.allCases {
            let bare = try ink(render(layout, Self.entry(display), mode: .vibrant))
            let drawn = try ink(render(layout, withPoints, mode: .vibrant))
            if layout == .chart {
                #expect(drawn > bare + 100, "the line")
            } else {
                #expect(drawn == bare)
            }
        }
    }

    // MARK: Fixtures

    private static let noReading = GlucoseDisplay(nil, target: range)

    /// A `cgm` reading 5 minutes old.
    private static func display(_ value: Double, trend: Trend?, target: TargetRange) -> GlucoseDisplay {
        GlucoseDisplay(CurrentGlucose(point: GlucosePoint(time: now.addingTimeInterval(-300), mmol: value, provenance: .cgm, seq: 1), trend: trend), target: target)
    }

    private static func entry(_ display: GlucoseDisplay) -> GlucoseEntry {
        GlucoseEntry(date: now, display: display, chart: [])
    }

    private static func size(_ layout: GlucoseLayout) -> CGSize {
        switch layout {
        case .circular: CGSize(width: 72, height: 72)
        case .rectangular, .chart: CGSize(width: 160, height: 72)
        case .small: CGSize(width: 130, height: 130)
        }
    }

    // MARK: Rendering

    private func render(_ layout: GlucoseLayout, _ entry: GlucoseEntry, mode: WidgetRenderingMode, opensGraph: Bool? = nil) throws -> [UInt8] {
        try pixels(
            of: GlucoseLayoutView(entry: entry, layout: layout, renderingMode: mode, opensGraph: opensGraph).buttonStyle(.plain),
            size: Self.size(layout)
        )
    }

    /// The number of buttons the layout draws: each is drawn as a 10-point square of one colour.
    private func buttons(in layout: GlucoseLayout, _ entry: GlucoseEntry, mode: WidgetRenderingMode, opensGraph: Bool) throws -> Int {
        let view = GlucoseLayoutView(entry: entry, layout: layout, renderingMode: mode, opensGraph: opensGraph).buttonStyle(MarkerStyle())
        let data = try pixels(of: view, size: Self.size(layout))
        var marked = 0
        for index in stride(from: 0, to: data.count, by: 4) where data[index] > 200 && data[index + 1] < 50 && data[index + 2] > 200 {
            marked += 1
        }
        return Int((Double(marked) / 400).rounded())
    }

    /// The small layout's three buttons, drawn alone at its width.
    private func launchRowInk(_ layout: GlucoseLayout) throws -> Double {
        guard layout == .small else { return 0 }
        return try ink(pixels(of: LaunchRow().buttonStyle(.plain).frame(width: Self.size(.small).width)))
    }

    /// The view's premultiplied RGBA pixels, drawn at scale 2 in the dark appearance.
    private func pixels(of view: some View, size: CGSize = CGSize(width: 160, height: 80)) throws -> [UInt8] {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark).frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(drawn)
        return data
    }

    /// How much is drawn: the sum of the pixels' coverage, which does not depend on where the
    /// drawing sits.
    private func ink(_ data: [UInt8]) -> Double {
        stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + Double(data[$1]) / 255 }
    }

    /// Pixels strongly green, and strongly orange, as the status tokens draw in the dark appearance.
    private static func hues(_ data: [UInt8]) -> (green: Int, amber: Int) {
        var green = 0
        var amber = 0
        for index in stride(from: 0, to: data.count, by: 4) where data[index + 3] > 200 {
            let red = Int(data[index])
            let greenValue = Int(data[index + 1])
            let blue = Int(data[index + 2])
            if greenValue > 150, red < 120, blue < 140 { green += 1 }
            if red > 200, greenValue > 110, greenValue < 200, blue < 80 { amber += 1 }
        }
        return (green, amber)
    }
}

/// Draws every button as a 10-point magenta square, so a test counts the buttons.
private struct MarkerStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Rectangle()
            .fill(Color(red: 1, green: 0, blue: 1))
            .frame(width: 10, height: 10)
    }
}
