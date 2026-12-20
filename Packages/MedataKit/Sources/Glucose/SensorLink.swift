import Foundation
import Platform

/// The Bluetooth central for the FreeStyle Libre 3+ (glucose design, Sensor): search, connect,
/// reconnect and restoration. Its conformer, `CentralSensorLink`, is the only code that imports
/// CoreBluetooth.
public protocol SensorLink: Sendable {
    /// Each Libre 3+ in range, once, under the name it announces, until the stream is cancelled.
    /// The search has no service filter, which the system allows only in the foreground (6.1).
    func search() -> AsyncStream<FoundSensor>
    /// One connection to the peripheral `id`: Bluetooth's state as it is reported, `.connected`
    /// once the sensor is in range, then `.disconnected`, after which the stream gives nothing
    /// more. The connect stays pending until the sensor is in range; cancelling the stream
    /// cancels it, and any connection made (6.4).
    func connect(_ id: UUID) -> AsyncStream<LinkEvent>
}

/// A sensor a pairing search found.
public struct FoundSensor: Sendable, Identifiable, Equatable {
    public let id: UUID
    /// The name the sensor announces.
    public let name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public enum LinkEvent: Sendable {
    case bluetooth(BluetoothState)
    case connected(any SensorChannel)
    case disconnected
}

/// Bluetooth authorisation and power, as the central reports them.
public enum BluetoothState: Sendable, Equatable, Codable {
    case poweredOn, poweredOff, unauthorised, unsupported
}

/// The open connection to the Libre 3+, as the decoder uses it. Made by `SensorLink`, so the
/// decoder imports no CoreBluetooth. A characteristic is named by its UUID string.
public protocol SensorChannel: Sendable {
    func write(_ data: Data, to characteristic: String) async throws
    func notifications(from characteristic: String) -> AsyncStream<Data>
}

/// Whether a peripheral's announced name is the sensor's. The Libre 3 announces a name starting
/// `ABBOTT` (the `research` branch, `docs/agent-notes/libre3-direct-ble.md`); the Libre 3+ name
/// waits on the capture.
func announcesLibre(_ name: String) -> Bool {
    name.hasPrefix("ABBOTT")
}

#if os(iOS)
import CoreBluetooth

/// `SensorLink` over one CoreBluetooth central, created with a restore identifier so the system
/// relaunches the app for the sensor and hands back its peripheral (6.4). The central is created
/// when first used, which asks for Bluetooth access (6.1).
///
/// `@unchecked Sendable`: every stored property is read and written only on `queue`, the
/// central's delegate queue, so no CoreBluetooth object crosses threads.
public final class CentralSensorLink: NSObject, SensorLink, @unchecked Sendable {
    static let restoreIdentifier = "rtob.MeData.glucose.sensor"

    private struct Search {
        let found: AsyncStream<FoundSensor>.Continuation
        var seen: Set<UUID> = []
    }

    /// One `connect` stream and what its open connection has found.
    private struct Link {
        let token: UUID
        let events: AsyncStream<LinkEvent>.Continuation
        var discovering = false
        var open = false
        var servicesPending = 0
        var characteristics: [String: CBCharacteristic] = [:]
        var writes: [String: [CheckedContinuation<Void, any Error>]] = [:]
        var notifications: [String: [AsyncStream<Data>.Continuation]] = [:]

        /// Fails the writes waiting and ends the notification streams.
        func close() {
            for waiting in writes.values.joined() {
                waiting.resume(throwing: SensorChannelError.disconnected)
            }
            for values in notifications.values.joined() {
                values.finish()
            }
        }
    }

    private let queue = DispatchQueue(label: "rtob.MeData.glucose.sensor")
    private var central: CBCentralManager?
    /// Every peripheral found, restored or retrieved, held so CoreBluetooth keeps it.
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var searches: [UUID: Search] = [:]
    /// By peripheral identifier.
    private var links: [UUID: Link] = [:]

    private let log = Log(category: "glucose")

    override public init() {
        super.init()
    }

    /// Creates the central now, with its restore identifier, so a launch the system makes for the
    /// sensor finds the central's delegate before launch ends (6.4). Creating it asks for
    /// Bluetooth access, so the app calls this only once a sensor is paired.
    public func createCentral() {
        queue.sync { _ = activeCentral() }
    }

    public func search() -> AsyncStream<FoundSensor> {
        let (stream, found) = AsyncStream<FoundSensor>.makeStream()
        let token = UUID()
        found.onTermination = { _ in self.queue.async { self.endSearch(token) } }
        queue.async {
            self.searches[token] = Search(found: found)
            self.scanIfReady()
        }
        return stream
    }

    public func connect(_ id: UUID) -> AsyncStream<LinkEvent> {
        let (stream, events) = AsyncStream<LinkEvent>.makeStream()
        let token = UUID()
        events.onTermination = { _ in self.queue.async { self.cancel(token, peripheral: id) } }
        queue.async {
            self.links[id]?.close()
            self.links[id] = Link(token: token, events: events)
            let central = self.activeCentral()
            Self.report(central.state, to: events)
            self.request(id)
        }
        return stream
    }

    // MARK: Central

    private func activeCentral() -> CBCentralManager {
        if let central { return central }
        let made = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier])
        central = made
        return made
    }

    private static func report(_ state: CBManagerState, to events: AsyncStream<LinkEvent>.Continuation) {
        switch state {
        case .poweredOn: events.yield(.bluetooth(.poweredOn))
        case .poweredOff: events.yield(.bluetooth(.poweredOff))
        case .unauthorized: events.yield(.bluetooth(.unauthorised))
        case .unsupported: events.yield(.bluetooth(.unsupported))
        case .unknown, .resetting: break
        @unknown default: break
        }
    }

    /// Issues the connect for `id` once Bluetooth is on. It stays pending until the sensor is in
    /// range, with the app suspended (6.4).
    private func request(_ id: UUID) {
        guard let central, central.state == .poweredOn, links[id] != nil, let peripheral = peripheral(id, in: central) else { return }
        switch peripheral.state {
        case .connected: discover(peripheral)
        case .connecting: break
        default: central.connect(peripheral)
        }
    }

    private func peripheral(_ id: UUID, in central: CBCentralManager) -> CBPeripheral? {
        if let known = peripherals[id] { return known }
        guard let retrieved = central.retrievePeripherals(withIdentifiers: [id]).first else { return nil }
        retrieved.delegate = self
        peripherals[id] = retrieved
        return retrieved
    }

    /// The stream for `id` was cancelled: drop the connection or the pending connect.
    private func cancel(_ token: UUID, peripheral id: UUID) {
        guard links[id]?.token == token, let link = links.removeValue(forKey: id) else { return }
        link.close()
        if let central, let peripheral = peripherals[id], peripheral.state != .disconnected {
            central.cancelPeripheralConnection(peripheral)
        }
    }

    private func disconnected(_ id: UUID) {
        guard let link = links.removeValue(forKey: id) else { return }
        link.close()
        link.events.yield(.disconnected)
        link.events.finish()
    }

    // MARK: Search

    private func scanIfReady() {
        guard !searches.isEmpty else { return }
        let central = activeCentral()
        if central.state == .poweredOn, !central.isScanning {
            central.scanForPeripherals(withServices: nil)
        }
    }

    private func endSearch(_ token: UUID) {
        searches[token] = nil
        if searches.isEmpty, let central, central.isScanning {
            central.stopScan()
        }
    }

    // MARK: Channel

    /// Finds every service and characteristic, then hands the connection over as a channel.
    private func discover(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard let link = links[id], !link.discovering, !link.open else { return }
        links[id]?.discovering = true
        peripheral.discoverServices(nil)
    }

    private func opened(_ id: UUID) {
        guard links[id]?.open == false else { return }
        links[id]?.open = true
        links[id]?.events.yield(.connected(PeripheralChannel(link: self, peripheral: id)))
    }

    fileprivate func write(_ data: Data, to characteristic: String, on id: UUID) async throws {
        try await withCheckedThrowingContinuation { (written: CheckedContinuation<Void, any Error>) in
            queue.async {
                guard let peripheral = self.peripherals[id], let target = self.links[id]?.characteristics[characteristic] else {
                    written.resume(throwing: SensorChannelError.noCharacteristic)
                    return
                }
                guard target.properties.contains(.write) else {
                    peripheral.writeValue(data, for: target, type: .withoutResponse)
                    written.resume()
                    return
                }
                self.links[id]?.writes[characteristic, default: []].append(written)
                peripheral.writeValue(data, for: target, type: .withResponse)
            }
        }
    }

    fileprivate func notifications(from characteristic: String, on id: UUID) -> AsyncStream<Data> {
        let (stream, values) = AsyncStream<Data>.makeStream()
        queue.async {
            guard let peripheral = self.peripherals[id], let target = self.links[id]?.characteristics[characteristic] else {
                values.finish()
                return
            }
            self.links[id]?.notifications[characteristic, default: []].append(values)
            peripheral.setNotifyValue(true, for: target)
        }
        return stream
    }
}

extension CentralSensorLink: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        for (id, link) in links {
            Self.report(central.state, to: link.events)
            if central.state == .poweredOn {
                request(id)
            } else if link.discovering || link.open {
                // Bluetooth went off under the connection; the next connect waits for it.
                disconnected(id)
            }
        }
        scanIfReady()
    }

    /// The system relaunched the app for the sensor: keep its peripheral, so the source's
    /// connect picks it up and the session starts again (6.4).
    public func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        log.info("sensor_restored", .count(restored.count))
        for peripheral in restored {
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name, announcesLibre(name) else { return }
        let id = peripheral.identifier
        peripheral.delegate = self
        peripherals[id] = peripheral
        for token in searches.keys where searches[token]?.seen.contains(id) == false {
            searches[token]?.seen.insert(id)
            searches[token]?.found.yield(FoundSensor(id: id, name: name))
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        discover(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?) {
        disconnected(peripheral.identifier)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?) {
        disconnected(peripheral.identifier)
    }
}

extension CentralSensorLink: CBPeripheralDelegate {
    /// A discovery that fails opens the channel with what was found; the decoder then fails on
    /// what it cannot reach, which shows as `Cannot read sensor`.
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        let id = peripheral.identifier
        let services = peripheral.services ?? []
        guard error == nil, !services.isEmpty else { return opened(id) }
        links[id]?.servicesPending = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        let id = peripheral.identifier
        guard links[id] != nil else { return }
        for characteristic in service.characteristics ?? [] {
            links[id]?.characteristics[characteristic.uuid.uuidString] = characteristic
        }
        links[id]?.servicesPending -= 1
        if links[id]?.servicesPending == 0 {
            opened(id)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        let id = peripheral.identifier
        let key = characteristic.uuid.uuidString
        guard let waiting = links[id]?.writes[key]?.first else { return }
        links[id]?.writes[key]?.removeFirst()
        if let error {
            waiting.resume(throwing: error)
        } else {
            waiting.resume()
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard error == nil, let value = characteristic.value else { return }
        for values in links[peripheral.identifier]?.notifications[characteristic.uuid.uuidString] ?? [] {
            values.yield(value)
        }
    }
}

/// The open connection as the decoder uses it; every call goes through the link's queue.
private struct PeripheralChannel: SensorChannel {
    let link: CentralSensorLink
    let peripheral: UUID

    func write(_ data: Data, to characteristic: String) async throws {
        try await link.write(data, to: characteristic, on: peripheral)
    }

    func notifications(from characteristic: String) -> AsyncStream<Data> {
        link.notifications(from: characteristic, on: peripheral)
    }
}

enum SensorChannelError: Error {
    /// The sensor has no characteristic of that UUID.
    case noCharacteristic
    /// The connection closed before the write was answered.
    case disconnected
}
#endif
