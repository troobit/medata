import Foundation
import LibreLinkUp
import Platform

/// A sensor a pairing search found, under the name it announces (glucose 6.1).
public struct FoundSensor: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public enum BluetoothState: Sendable, Equatable {
    case poweredOn, poweredOff, unauthorised, unsupported
}

public enum LinkEvent: Sendable {
    case bluetooth(BluetoothState)
    /// The sensor is connected; a session can run on the channel.
    case connected(any SensorChannel)
    case disconnected
}

/// The Bluetooth central as the sensor source uses it (glucose design, Sensor).
public protocol SensorLink: Sendable {
    /// Every Libre 3+ in range, each once. Foreground only. The search runs until the stream is dropped.
    func search() -> AsyncStream<FoundSensor>
    /// Connects to the sensor and leaves the connection pending until it is in range. The
    /// connection is cancelled when the stream is dropped. After `.disconnected` the caller
    /// connects again.
    func connect(_ id: UUID) -> AsyncStream<LinkEvent>
}

/// The name a sensor announces.
enum SensorName {
    /// Whether a peripheral announcing `name` is a sensor the search shows. This is the Libre 3
    /// name the `research` branch records (`docs/agent-notes/libre3-direct-ble.md`); the Libre 3+
    /// name waits on the capture (glucose design, Not yet designed).
    static func matches(_ name: String) -> Bool {
        name.hasPrefix("ABBOTT")
    }
}

#if os(iOS)
import CoreBluetooth

/// The `SensorLink` over CoreBluetooth, and the only code that imports it. The central is created
/// at the first search or connection, which is when the system asks for Bluetooth access (6.1),
/// and with a restore identifier, so the system relaunches the app for the sensor (6.4).
///
/// Everything below `queue` is read and written on `queue` only, which is also the central's.
public final class BluetoothSensorLink: NSObject, SensorLink, CBCentralManagerDelegate, @unchecked Sendable {
    static let restoreIdentifier = "rtob.MeData.sensor"

    private let queue = DispatchQueue(label: "rtob.MeData.sensor")
    private let log = Log(category: "glucose")
    private lazy var central = CBCentralManager(
        delegate: self, queue: queue, options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier]
    )

    private var searching: (id: UUID, found: AsyncStream<FoundSensor>.Continuation, seen: Set<UUID>)?
    private var connection: (id: UUID, sensor: UUID, events: AsyncStream<LinkEvent>.Continuation)?
    /// The peripheral being connected or connected. CoreBluetooth does not keep it alive.
    private var peripheral: CBPeripheral?
    private var channel: BluetoothChannel?
    /// What the system handed back when it relaunched the app.
    private var restored: [CBPeripheral] = []

    override public init() {
        super.init()
    }

    /// Creates the central now. The app calls this as it launches when a sensor is paired and
    /// selected, so a launch the system makes for the sensor finds the central's delegate (6.4).
    public func createCentral() {
        queue.sync { _ = central }
    }

    public func search() -> AsyncStream<FoundSensor> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                queue.async {
                    guard self.searching?.id == id else { return }
                    self.searching = nil
                    if self.central.state == .poweredOn { self.central.stopScan() }
                }
            }
            queue.async {
                self.searching?.found.finish()
                self.searching = (id, continuation, [])
                self.scanIfAble()
            }
        }
    }

    public func connect(_ sensor: UUID) -> AsyncStream<LinkEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                queue.async {
                    guard self.connection?.id == id else { return }
                    self.connection = nil
                    self.drop()
                }
            }
            queue.async {
                self.connection?.events.finish()
                self.drop()
                self.connection = (id, sensor, continuation)
                if let state = Self.state(self.central.state) { continuation.yield(.bluetooth(state)) }
                self.connectIfAble()
            }
        }
    }

    // MARK: On `queue`

    private func scanIfAble() {
        guard searching != nil, central.state == .poweredOn else { return }
        // No service filter: the sensor's advertised service is not known. Such a scan finds
        // nothing in the background, which keeps pairing to the foreground (6.1).
        central.scanForPeripherals(withServices: nil)
    }

    private func connectIfAble() {
        guard let connection, peripheral == nil, central.state == .poweredOn else { return }
        let known = restored.first { $0.identifier == connection.sensor }
            ?? central.retrievePeripherals(withIdentifiers: [connection.sensor]).first
        guard let known else { return }
        peripheral = known
        if known.state == .connected {
            open(known)
        } else {
            // No timeout: the request stays pending until the sensor is in range, with the app suspended (6.4).
            central.connect(known)
        }
    }

    /// Finds the sensor's characteristics, then announces the connection.
    private func open(_ peripheral: CBPeripheral) {
        let channel = BluetoothChannel(peripheral: peripheral, queue: queue) { [weak self] in
            self?.connection?.events.yield(.connected($0))
        }
        self.channel = channel
        peripheral.delegate = channel
        peripheral.discoverServices(nil)
    }

    /// Ends the connection or the pending request, if there is one.
    private func drop() {
        channel?.close()
        channel = nil
        if let peripheral, central.state == .poweredOn { central.cancelPeripheralConnection(peripheral) }
        peripheral = nil
    }

    private func lost(_ lost: CBPeripheral) {
        guard lost.identifier == peripheral?.identifier else { return }
        channel?.close()
        channel = nil
        peripheral = nil
        connection?.events.yield(.disconnected)
    }

    private static func state(_ state: CBManagerState) -> BluetoothState? {
        switch state {
        case .poweredOn: .poweredOn
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorised
        case .unsupported: .unsupported
        case .unknown, .resetting: nil
        @unknown default: nil
        }
    }

    // MARK: CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard let state = Self.state(central.state) else { return }
        connection?.events.yield(.bluetooth(state))
        if state == .poweredOn {
            scanIfAble()
            connectIfAble()
        } else if let peripheral {
            // The system drops the connection without saying so when Bluetooth goes off.
            lost(peripheral)
        }
    }

    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        log.info(GlucoseLog.sensorRestored(peripherals: restored.count))
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let announced = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        guard let name = announced, SensorName.matches(name), searching?.seen.insert(peripheral.identifier).inserted == true else { return }
        searching?.found.yield(FoundSensor(id: peripheral.identifier, name: name))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == self.peripheral?.identifier else { return }
        open(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        lost(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        lost(peripheral)
    }
}

/// One open connection. Read and written on the link's queue only.
private final class BluetoothChannel: NSObject, SensorChannel, CBPeripheralDelegate, @unchecked Sendable {
    private let peripheral: CBPeripheral
    private let queue: DispatchQueue
    private let ready: (BluetoothChannel) -> Void
    private var servicesToSearch = 0
    private var closed = false
    private var notifications: [CBUUID: AsyncStream<Data>.Continuation] = [:]
    private var writes: [CBUUID: CheckedContinuation<Void, any Error>] = [:]

    /// `ready` is called once, on `queue`, when every characteristic has been found.
    init(peripheral: CBPeripheral, queue: DispatchQueue, ready: @escaping (BluetoothChannel) -> Void) {
        self.peripheral = peripheral
        self.queue = queue
        self.ready = ready
    }

    func write(_ data: Data, to characteristic: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            queue.async {
                guard !self.closed, let target = self.characteristic(characteristic) else {
                    continuation.resume(throwing: self.closed ? SensorReadFailure.refused : SensorReadFailure.unrecognised)
                    return
                }
                guard target.properties.contains(.write) else {
                    self.peripheral.writeValue(data, for: target, type: .withoutResponse)
                    continuation.resume()
                    return
                }
                self.writes.removeValue(forKey: target.uuid)?.resume(throwing: SensorReadFailure.refused)
                self.writes[target.uuid] = continuation
                self.peripheral.writeValue(data, for: target, type: .withResponse)
            }
        }
    }

    func notifications(from characteristic: String) -> AsyncStream<Data> {
        AsyncStream { continuation in
            queue.async {
                guard !self.closed, let target = self.characteristic(characteristic) else {
                    continuation.finish()
                    return
                }
                self.notifications.removeValue(forKey: target.uuid)?.finish()
                self.notifications[target.uuid] = continuation
                self.peripheral.setNotifyValue(true, for: target)
            }
        }
    }

    /// The connection is gone: nothing more arrives, and a write that was waiting fails.
    func close() {
        closed = true
        notifications.values.forEach { $0.finish() }
        notifications = [:]
        writes.values.forEach { $0.resume(throwing: SensorReadFailure.refused) }
        writes = [:]
    }

    private func characteristic(_ uuid: String) -> CBCharacteristic? {
        let wanted = CBUUID(string: uuid)
        return peripheral.services?.lazy.compactMap { $0.characteristics?.first { $0.uuid == wanted } }.first
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let services = peripheral.services ?? []
        servicesToSearch = services.count
        services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
        if services.isEmpty { ready(self) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        servicesToSearch -= 1
        if servicesToSearch == 0 { ready(self) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let value = characteristic.value, error == nil else { return }
        notifications[characteristic.uuid]?.yield(value)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard let write = writes.removeValue(forKey: characteristic.uuid) else { return }
        if error == nil {
            write.resume()
        } else {
            write.resume(throwing: SensorReadFailure.refused)
        }
    }
}
#endif
