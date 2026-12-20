import Glucose
import Platform
import Records
import SwiftUI
import Tokens
import WidgetShared

/// Glucose settings (glucose 12): the `cgm` connection, the three sources with their states, the
/// Apple Health writers, the hold window, the target range and the disputed count, and nothing
/// else (12.1, 12.4). States and times follow the sources while the page shows (12.3).
struct GlucoseSettingsPage: View {
    @Bindable var glucose: GlucoseService
    let sources: GlucoseSources

    @State private var writers: [HealthWriter] = []
    @State private var showsSignIn = false
    @State private var showsPairing = false

    var body: some View {
        Form {
            connection
            appleHealth
            libreLinkUp
            sensor
            if !writers.isEmpty {
                healthWriters
            }
            holdWindow
            target
            disputed
        }
        .accessibilityIdentifier("GlucoseSettingsPage")
        .navigationTitle("Glucose")
        // A read of Apple Health may have met a new writer.
        .task(id: sources.status[.appleHealth]) { await loadWriters() }
        .pageSheet(LibreLinkUpSignInPage.sheetName, isPresented: $showsSignIn) {
            NavigationStack {
                LibreLinkUpSignInPage(source: sources.libreLinkUp)
            }
        }
        .pageSheet(SensorPairingPage.sheetName, isPresented: $showsPairing) {
            NavigationStack {
                SensorPairingPage(source: sources.sensor)
            }
        }
    }

    // MARK: Sections

    /// `Sensor` or `LibreLinkUp`, changed only here (5.8).
    private var connection: some View {
        Section {
            Picker("cgm connection", selection: Binding(get: { sources.cgmConnection }, set: select)) {
                Text("Sensor").tag(CgmConnection.sensor)
                Text("LibreLinkUp").tag(CgmConnection.libreLinkUp)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("GlucoseConnection")
        } header: {
            header("cgm connection", "connection")
        }
    }

    private var appleHealth: some View {
        Section {
            if sources.status[.appleHealth]?.state == .noReadingsReceived {
                // HealthKit does not reveal a denial (4.4; platform 3.7).
                PermissionNotice(.undetermined, receivedData: false, deniedLine: "", noDataLine: SourceState.noReadingsReceived.line.state)
            } else {
                state(sources.status[.appleHealth]?.state ?? .notConnected, of: .appleHealth)
            }
            time("Last reading", sources.status[.appleHealth]?.lastReadingAt, "GlucoseLastReading.appleHealth")
            let connected = SourceDefaults(.appleHealth, defaults: .standard).connected
            Button(connected ? "Disconnect" : "Connect") {
                let source = sources.appleHealth
                Task { connected ? await source.disconnect() : await source.connect() }
            }
            .accessibilityIdentifier("GlucoseAction.appleHealth")
        } header: {
            header("Apple Health", "appleHealth")
        }
    }

    private var libreLinkUp: some View {
        Section {
            let status = sources.status[.libreLinkUp]
            state(status?.state ?? .notConnected, of: .libreLinkUp)
            time("Last reading", status?.lastReadingAt, "GlucoseLastReading.libreLinkUp")
            time("Last successful fetch", status?.lastSuccessAt, "GlucoseLastFetch.libreLinkUp")
            if SourceDefaults(.libreLinkUp, defaults: .standard).connected {
                Button("Disconnect") {
                    let source = sources.libreLinkUp
                    Task { await source.disconnect() }
                }
                .accessibilityIdentifier("GlucoseAction.libreLinkUp")
            } else {
                Button("Connect") { showsSignIn = true }
                    .accessibilityIdentifier("GlucoseAction.libreLinkUp")
            }
        } header: {
            header("LibreLinkUp", "libreLinkUp")
        }
    }

    /// The sensor's state is derived again every 10 seconds, so `Connected` becomes `No signal`
    /// with no event (6.6).
    private var sensor: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 10)) { context in
                let conditions = sources.sensorConditions
                let state = SensorState.derive(conditions, cgmConnection: sources.cgmConnection, at: max(context.date, .now))
                if state == .bluetoothDenied {
                    PermissionNotice(.denied, receivedData: conditions.lastReadingAt != nil, deniedLine: state.line.state)
                } else {
                    self.state(.sensor(state), of: .sensor)
                }
            }
            time("Last reading", sources.sensorConditions.lastReadingAt, "GlucoseLastReading.sensor")
            if sources.sensorConditions.paired {
                Button("Disconnect") {
                    let source = sources.sensor
                    Task { await source.disconnect() }
                }
                .accessibilityIdentifier("GlucoseAction.sensor")
            } else {
                Button("Pair") { showsPairing = true }
                    .accessibilityIdentifier("GlucoseAction.sensor")
            }
        } header: {
            header("Sensor", "sensor")
        }
    }

    /// Each app or device that has written a sample read, set to `cgm` or `bgl` (4.5).
    private var healthWriters: some View {
        Section {
            ForEach(writers, id: \.bundleID) { writer in
                Picker(writer.name, selection: Binding(get: { writer.provenance }, set: { set($0, for: writer) })) {
                    Text(Provenance.cgm.rawValue).tag(Provenance.cgm)
                    Text(Provenance.bgl.rawValue).tag(Provenance.bgl)
                }
                .accessibilityIdentifier("GlucoseWriter.\(writer.bundleID)")
            }
        } header: {
            header("Apple Health writers", "writers")
        }
    }

    /// 5 to 30 minutes in steps of 5 (8.2).
    private var holdWindow: some View {
        Section {
            Stepper(value: $glucose.settings.holdWindowMinutes, in: 5...30, step: 5) {
                Text("\(glucose.settings.holdWindowMinutes) min")
            }
            .accessibilityIdentifier("GlucoseHoldWindow")
        } header: {
            header("Hold window", "holdWindow")
        }
    }

    /// Lower bound 3.0 to 6.0 and upper 6.1 to 15.0, in steps of 0.1 (9.2). The settings keep
    /// each to one decimal place.
    private var target: some View {
        Section {
            Stepper(value: bound(\.lower), in: 3.0...6.0, step: 0.1) {
                LabeledContent("Lower", value: Self.mmol(glucose.settings.target.lower))
            }
            .accessibilityIdentifier("GlucoseTargetLower")
            Stepper(value: bound(\.upper), in: 6.1...15.0, step: 0.1) {
                LabeledContent("Upper", value: Self.mmol(glucose.settings.target.upper))
            }
            .accessibilityIdentifier("GlucoseTargetUpper")
        } header: {
            header("Target range", "target")
        }
    }

    /// Stored readings marked disputed (2.3).
    private var disputed: some View {
        Section {
            Text("\(glucose.disputedCount)")
                .accessibilityIdentifier("GlucoseDisputed")
        } header: {
            header("Disputed readings", "disputed")
        }
    }

    // MARK: Rows

    private func header(_ title: String, _ name: String) -> some View {
        Text(title)
            .accessibilityIdentifier("GlucoseSection.\(name)")
    }

    /// A source's state, with the reason when it is not working (3.2).
    private func state(_ state: SourceState, of source: SourceID) -> some View {
        let line = state.line
        return VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(line.state)
            if let reason = line.reason {
                Text(reason)
                    .font(.secondaryValue)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("GlucoseState.\(source.rawValue)")
    }

    @ViewBuilder
    private func time(_ title: String, _ date: Date?, _ identifier: String) -> some View {
        if let date {
            LabeledContent(title, value: EventText.dateTime(date))
                .accessibilityIdentifier(identifier)
        }
    }

    // MARK: Actions

    private func select(_ connection: CgmConnection) {
        // Immediate, so the choice is stored before the picker draws again.
        Task.immediate { await sources.select(connection) }
    }

    private func set(_ provenance: Provenance, for writer: HealthWriter) {
        let source = sources.appleHealth
        Task {
            try? await source.setProvenance(provenance, forWriter: writer.bundleID)
            await loadWriters()
        }
    }

    /// Keeps the list as it was if the writers cannot be read.
    private func loadWriters() async {
        if let read = try? await sources.appleHealth.writers() {
            writers = read
        }
    }

    private func bound(_ side: KeyPath<TargetRange, Double>) -> Binding<Double> {
        Binding {
            glucose.settings.target[keyPath: side]
        } set: { value in
            let range = glucose.settings.target
            glucose.settings.target = side == \.lower
                ? TargetRange(lower: value, upper: range.upper)
                : TargetRange(lower: range.lower, upper: value)
        }
    }

    private static func mmol(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_IE")))) mmol/L"
    }
}
