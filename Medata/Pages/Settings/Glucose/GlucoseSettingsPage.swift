import Glucose
import Records
import SwiftUI
import Tokens
import WidgetShared

/// Glucose settings (glucose 12): the `cgm` connection, the three sources, the Apple Health
/// writers, the hold window, the target range and the count of disputed readings, and nothing
/// else. The states and times follow the sources while the page shows (12.3).
struct GlucoseSettingsPage: View {
    @Environment(GlucoseSources.self) private var sources
    @Environment(GlucoseService.self) private var glucose
    /// What the picker shows. The source's own change of selection takes a moment to follow.
    @State private var connection = CgmConnection.libreLinkUp
    @State private var writers: [HealthWriter] = []
    @State private var showsSignIn = false
    @State private var showsPairing = false

    var body: some View {
        Form {
            connectionSection
            appleHealth
            libreLinkUp
            SensorSection(sources: sources, pair: { showsPairing = true })
            writersSection
            GlucoseRulesSections(glucose: glucose)
        }
        .accessibilityIdentifier("GlucoseSettingsPage")
        .noteScreen("Settings/Glucose")
        .navigationTitle("Glucose")
        .pageSheet(LibreLinkUpSignInPage.sheetName, isPresented: $showsSignIn) {
            NavigationStack { LibreLinkUpSignInPage(source: sources.libreLinkUp) }
        }
        .pageSheet(SensorPairingPage.sheetName, isPresented: $showsPairing) {
            NavigationStack { SensorPairingPage(sensor: sources.sensor) }
        }
        .onChange(of: sources.cgmConnection, initial: true) { connection = sources.cgmConnection }
        // A read of Apple Health is when a writer is first seen.
        .task(id: sources.status[.appleHealth]) { writers = sources.healthWriters() }
    }

    /// The choice between the sensor and LibreLinkUp, changed here and nowhere else (5.8).
    private var connectionSection: some View {
        Section {
            Picker("cgm connection", selection: $connection) {
                Text("Sensor").tag(CgmConnection.sensor)
                Text("LibreLinkUp").tag(CgmConnection.libreLinkUp)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("GlucoseConnection")
            .onChange(of: connection) {
                Task { await sources.select(connection) }
            }
        } header: {
            SectionTitle("cgm connection")
        }
    }

    private var appleHealth: some View {
        let status = sources.status[.appleHealth] ?? SourceStatus(state: .notConnected)
        return Section {
            if status.state == .noReadingsReceived {
                // Connected, and nothing has ever been delivered: neither granted nor denied is claimed (4.4).
                PermissionNotice(.undetermined, receivedData: false, deniedLine: "", noDataLine: status.state.line)
            } else {
                SourceStateRow(source: .appleHealth, state: status.state)
            }
            TimeRow("Last reading", status.lastReadingAt, identifier: "GlucoseLastReading.appleHealth")
            SourceAction(source: .appleHealth, connected: status.state != .notConnected, connect: {
                Task { await sources.appleHealth.connect() }
            }, disconnect: {
                Task { await sources.appleHealth.disconnect() }
            })
        } header: {
            SectionTitle("Apple Health")
        }
    }

    private var libreLinkUp: some View {
        let status = sources.status[.libreLinkUp] ?? SourceStatus(state: .notConnected)
        return Section {
            SourceStateRow(source: .libreLinkUp, state: status.state)
            TimeRow("Last reading", status.lastReadingAt, identifier: "GlucoseLastReading.libreLinkUp")
            TimeRow("Last fetch", status.lastSuccessAt, identifier: "GlucoseLastFetch")
            SourceAction(source: .libreLinkUp, connected: status.state != .notConnected, connect: {
                showsSignIn = true
            }, disconnect: {
                Task { await sources.libreLinkUp.disconnect() }
            })
        } header: {
            SectionTitle("LibreLinkUp")
        }
    }

    /// Every app or device whose samples have been read, each stored as `cgm` or `bgl` (4.5).
    private var writersSection: some View {
        Section {
            ForEach(writers, id: \.bundleID) { writer in
                LabeledContent(writer.name) {
                    Picker(writer.name, selection: Binding(get: { writer.provenance }, set: { provenance in
                        sources.setProvenance(provenance, ofHealthWriter: writer.bundleID)
                        writers = sources.healthWriters()
                    })) {
                        Text(Provenance.cgm.rawValue).tag(Provenance.cgm)
                        Text(Provenance.bgl.rawValue).tag(Provenance.bgl)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("GlucoseWriter.\(writer.bundleID)")
                }
            }
        } header: {
            SectionTitle("Apple Health writers")
        }
    }
}

/// The sensor's section. Its state is worked out again every 10 seconds, since `Connected`
/// becomes `No signal` with no event (6.6).
private struct SensorSection: View {
    let sources: GlucoseSources
    let pair: () -> Void
    /// What the state is worked out from; nil until the sensor has been asked.
    @State private var inputs: SensorState.Inputs?

    var body: some View {
        let status = sources.status[.sensor]
        Section {
            TimelineView(.periodic(from: .now, by: 10)) { context in
                stateRow(state(at: max(context.date, .now)))
                    // The inputs are asked for again at each tick and whenever the sensor says something.
                    .task(id: Asked(date: context.date, status: status)) { inputs = await sources.sensor.inputs }
            }
            TimeRow("Last reading", status?.lastReadingAt, identifier: "GlucoseLastReading.sensor")
            SourceAction(source: .sensor, connectLabel: "Pair", connected: inputs?.paired ?? false, connect: pair, disconnect: {
                Task { await sources.sensor.disconnect() }
            })
        } header: {
            SectionTitle("Sensor")
        }
    }

    private struct Asked: Equatable {
        let date: Date
        let status: SourceStatus?
    }

    private func state(at instant: Date) -> SensorState {
        if let inputs { return SensorState.derive(inputs, at: instant) }
        if case .sensor(let state) = sources.status[.sensor]?.state { return state }
        return .notPaired
    }

    @ViewBuilder
    private func stateRow(_ state: SensorState) -> some View {
        if state == .bluetoothDenied {
            PermissionNotice(.denied, receivedData: false, deniedLine: state.line)
        } else {
            SourceStateRow(source: .sensor, state: .sensor(state))
        }
    }
}

/// The hold window, the target range and the count of disputed readings (8.2, 9.2, 2.3). A
/// change is stored at once and touches no record.
private struct GlucoseRulesSections: View {
    @Bindable var glucose: GlucoseService

    var body: some View {
        Section {
            Stepper(value: $glucose.settings.holdWindowMinutes, in: 5...30, step: 5) {
                LabeledContent("Hold window", value: "\(glucose.settings.holdWindowMinutes) min")
            }
            .accessibilityIdentifier("GlucoseHoldWindow")
        }
        Section {
            bound("Lower", \.lower, in: 3.0...6.0, identifier: "GlucoseTargetLower")
            bound("Upper", \.upper, in: 6.1...15.0, identifier: "GlucoseTargetUpper")
        } header: {
            SectionTitle("Target range")
        }
        Section {
            LabeledContent("Disputed readings", value: "\(glucose.disputedCount)")
                .accessibilityIdentifier("GlucoseDisputed")
        }
    }

    private func bound(_ title: String, _ bound: KeyPath<TargetRange, Double>, in limits: ClosedRange<Double>, identifier: String) -> some View {
        let value = Binding(get: { glucose.settings.target[keyPath: bound] }, set: { new in
            let target = glucose.settings.target
            glucose.settings.target = bound == \.lower ? TargetRange(lower: new, upper: target.upper) : TargetRange(lower: target.lower, upper: new)
        })
        return Stepper(value: value, in: limits, step: 0.1) {
            LabeledContent(title, value: String(format: "%.1f mmol/L", value.wrappedValue))
        }
        .accessibilityIdentifier(identifier)
    }
}

// MARK: Rows

/// A section's title as written: `cgm` stays in lower case (1.5).
private struct SectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .textCase(nil)
    }
}

/// A source's one state, and beneath it the reason when it is not working or cannot be read (3.2, 6.7).
private struct SourceStateRow: View {
    let source: SourceID
    let state: SourceState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(state.line)
                .accessibilityIdentifier("GlucoseState.\(source.rawValue)")
            if let reason {
                Text(reason)
                    .font(.metadata)
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityIdentifier("GlucoseReason.\(source.rawValue)")
            }
        }
    }

    private var reason: String? {
        switch state {
        case .notWorking(let failure): failure.line
        case .sensor(.cannotRead(let failure)): failure.line
        default: nil
        }
    }
}

/// A titled date and time, or `–` when there is none yet.
private struct TimeRow: View {
    let title: String
    let time: Date?
    let identifier: String

    init(_ title: String, _ time: Date?, identifier: String) {
        self.title = title
        self.time = time
        self.identifier = identifier
    }

    var body: some View {
        LabeledContent(title, value: time.map { EventText.dateTime($0) } ?? "–")
            .accessibilityIdentifier(identifier)
    }
}

/// A source's one action: connect while it is not set up, disconnect once it is (12.1).
private struct SourceAction: View {
    let source: SourceID
    var connectLabel = "Connect"
    let connected: Bool
    let connect: () -> Void
    let disconnect: () -> Void

    var body: some View {
        Group {
            if connected {
                Button("Disconnect", role: .destructive, action: disconnect)
            } else {
                Button(connectLabel, action: connect)
            }
        }
        .accessibilityIdentifier("GlucoseAction.\(source.rawValue)")
    }
}
