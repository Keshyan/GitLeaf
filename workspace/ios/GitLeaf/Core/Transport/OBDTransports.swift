import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif
#if canImport(CoreBluetooth)
import CoreBluetooth
#endif
#if canImport(Network)
import Network
#endif
#if canImport(ExternalAccessory)
import ExternalAccessory
#endif

/// Resumes a continuation at most once. Transport callbacks and timeouts race.
private final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var finished = false
    var onResume: (@Sendable () -> Void)?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(returning value: T) -> Bool {
        finish { $0.resume(returning: value) }
    }

    @discardableResult
    func resume(throwing error: Error) -> Bool {
        finish { $0.resume(throwing: error) }
    }

    private func finish(_ body: (CheckedContinuation<T, Error>) -> Void) -> Bool {
        lock.lock()
        guard !finished, let continuation else {
            lock.unlock()
            return false
        }
        finished = true
        self.continuation = nil
        let callback = onResume
        onResume = nil
        lock.unlock()
        body(continuation)
        callback?()
        return true
    }
}

private func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    timeoutError: OBDTransportError = .timeout,
    _ start: @escaping (@escaping (Result<T, Error>) -> Void) -> Void
) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let gate = ResumeOnce(cont)
        let sleeper = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            gate.resume(throwing: timeoutError)
        }
        gate.onResume = { sleeper.cancel() }
        start { result in
            switch result {
            case .success(let value):
                gate.resume(returning: value)
            case .failure(let error):
                gate.resume(throwing: error)
            }
        }
    }
}

private func withVoidTimeout(
    seconds: TimeInterval,
    timeoutError: OBDTransportError = .timeout,
    _ start: @escaping (@escaping (Result<Void, Error>) -> Void) -> Void
) async throws {
    try await withTimeout(seconds: seconds, timeoutError: timeoutError, start)
}

public struct DiscoveredBluetoothDevice: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var rssi: Int
    public var matched: Bool
}

#if canImport(CoreBluetooth)
/// CoreBluetooth BLE 4.0/5.0 Transport covering Veepeak, OBDLink CX, Vgate iCar Pro, vLinker, LELink², Carista & Generic ELM327 BLE.
public final class BLEOBDTransport: NSObject, OBDTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    public private(set) var name: String = "BLE OBD2 Adapter"
    public private(set) var isConnected: Bool = false

    private static let knownServiceUUIDs: [CBUUID] = [
        CBUUID(string: "FFF0"),
        CBUUID(string: "FFE0"),
        CBUUID(string: "18F0"),
        CBUUID(string: "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"),
        CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    ]

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var txChar: CBCharacteristic?
    private var rxChar: CBCharacteristic?
    private var connectFinish: ((Result<Void, Error>) -> Void)?
    private var responseFinish: ((Result<String, Error>) -> Void)?
    private var commandExchange = ELMCommandExchange(startedAt: .distantPast)
    private var acceptingResponse = false
    private var connectOpen = false
    private let ioLock = NSLock()
    private let bleQueue = DispatchQueue(label: "gitleaf.ble")
    public var scanAllDevices = false
    public var trace: ((String, String) -> Void)?
    public var onDeviceDiscovered: ((DiscoveredBluetoothDevice) -> Void)?
    public var onLinkLost: ((String) -> Void)?
    public var onWidenedScan: (() -> Void)?
    public var commandTimeout: TimeInterval = OBDTiming.commandTimeoutSeconds
    private var phaseTicket = 0
    private var acceptedPeripheral = false
    private var notifyReady = false
    private var discovered: [UUID: CBPeripheral] = [:]
    private var servicePairs: [(known: Bool, service: String, tx: CBCharacteristic, rx: CBCharacteristic)] = []
    private var servicesLeft = 0
    /// Identifier of a connect we cancelled. Only that peripheral's disconnect is ignored.
    private var ignoredDisconnectID: UUID?
    private var preferredID: UUID?
    private var pickedID: UUID?
    private var preferredAttempt = false

    public func connect() async throws {
        try await open(scanAll: scanAllDevices, savedID: preferredID, pickedID: nil)
    }

    /// Filtered scan, then a separate 45 s window for the widened scan and the user's pick.
    /// `pickedID` is an explicit tap and is connected directly. `savedID` is only a first attempt.
    public func open(scanAll: Bool, savedID: UUID?, pickedID: UUID?) async throws {
        let includesSaved = pickedID == nil && savedID != nil && !scanAll
        let scanningAll = scanAll || pickedID != nil
        let budget = BLESessionPlan.budgetSeconds(scanningAll: scanningAll, includesSavedConnect: includesSaved)
        do {
            try await withTimeout(seconds: budget, timeoutError: .adapterNotFound) { finish in
                self.bleQueue.async {
                    self.connectFinish = finish
                    self.connectOpen = true
                    self.acceptedPeripheral = false
                    self.notifyReady = false
                    self.discovered.removeAll()
                    self.servicePairs.removeAll()
                    self.scanAllDevices = scanAll && pickedID == nil
                    self.preferredID = savedID
                    self.pickedID = pickedID
                    self.trace?("EVT", pickedID == nil ? "Bluetooth connect started" : "Bluetooth connect to picked device")
                    self.arm("Bluetooth state", seconds: OBDTiming.bluetoothStateSeconds, failure: "Timed out waiting for Bluetooth.")
                    self.central = CBCentralManager(delegate: self, queue: self.bleQueue)
                }
            }
            bleQueue.async { self.connectOpen = false }
        } catch {
            trace?("ERR", error.localizedDescription)
            disconnect()
            throw error
        }
    }

    /// Connects immediately when this scan is still open. Returns false when the caller must start a new session.
    public func tryChoose(_ id: UUID) -> Bool {
        bleQueue.sync {
            guard self.connectOpen, !self.acceptedPeripheral, let peripheral = self.discovered[id], let central = self.central else {
                return false
            }
            self.beginPeripheralConnect(peripheral, central: central)
            return true
        }
    }

    private func arm(_ name: String, seconds: TimeInterval, failure: String) {
        phaseTicket += 1
        let ticket = phaseTicket
        trace?("EVT", "Waiting for \(name)")
        bleQueue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.connectOpen, self.phaseTicket == ticket, !self.isConnected else { return }
            if self.preferredAttempt {
                self.trace?("ERR", "Remembered adapter timed out; scanning")
                self.fallBackToScan()
                return
            }
            self.trace?("ERR", "Timeout: \(name)")
            self.finishConnect(.failure(OBDTransportError.connectionFailed(failure)))
        }
    }

    public func choose(_ id: UUID) {
        _ = tryChoose(id)
    }

    public func connectedIdentifier() -> UUID? {
        bleQueue.sync { self.isConnected ? self.peripheral?.identifier : nil }
    }

    private func tracks(_ peripheral: CBPeripheral) -> Bool {
        BLESessionPlan.callbackMatches(tracked: self.peripheral?.identifier, event: peripheral.identifier)
    }

    private func fallBackToScan() {
        preferredAttempt = false
        preferredID = nil
        acceptedPeripheral = false
        if let peripheral, let central {
            ignoredDisconnectID = peripheral.identifier
            central.cancelPeripheralConnection(peripheral)
        }
        self.peripheral = nil
        txChar = nil
        rxChar = nil
        isConnected = false
        scanAllDevices = true
        guard let central else {
            finishConnect(.failure(OBDTransportError.connectionFailed("Remembered adapter timed out.")))
            return
        }
        startScan(central, filtered: false)
    }

    private func beginPeripheralConnect(_ peripheral: CBPeripheral, central: CBCentralManager, remembered: Bool = false) {
        preferredAttempt = remembered
        acceptedPeripheral = true
        central.stopScan()
        trace?("EVT", "Scan stop")
        self.peripheral = peripheral
        self.name = peripheral.name ?? "BLE OBD2 Adapter"
        peripheral.delegate = self
        arm("connect", seconds: OBDTiming.bleConnectSeconds, failure: "Timed out connecting to the Bluetooth adapter.")
        central.connect(peripheral, options: nil)
    }

    public func disconnect() {
        bleQueue.async {
            self.connectOpen = false
            self.connectFinish = nil
            if let p = self.peripheral {
                self.ignoredDisconnectID = p.identifier
                self.central?.cancelPeripheralConnection(p)
            }
            self.central?.stopScan()
            self.peripheral = nil
            self.txChar = nil
            self.rxChar = nil
            self.isConnected = false
        }
    }

    public func sendCommand(_ command: String) async throws -> String {
        let payload = Data((command + "\r").utf8)
        do {
            return try await withTimeout(seconds: commandTimeout) { finish in
                self.bleQueue.async {
                    guard self.isConnected, let p = self.peripheral, let tx = self.txChar else {
                        finish(.failure(OBDTransportError.notConnected))
                        return
                    }
                    self.ioLock.lock()
                    self.commandExchange = ELMCommandExchange(startedAt: Date())
                    self.acceptingResponse = true
                    self.responseFinish = { result in
                        self.ioLock.lock()
                        self.acceptingResponse = false
                        self.responseFinish = nil
                        self.ioLock.unlock()
                        finish(result)
                    }
                    self.ioLock.unlock()
                    let writeType: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                    p.writeValue(payload, for: tx, type: writeType)
                }
            }
        } catch {
            let partial = bleQueue.sync { () -> String in
                let text = self.commandExchange.accumulator.buffer
                self.acceptingResponse = false
                self.responseFinish = nil
                return text
            }
            if ELMResponseRecovery.containsCANFrames(partial) {
                return partial
            }
            throw error
        }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard connectOpen else { return }
        trace?("BLE", "Bluetooth state \(central.state.rawValue)")
        if central.state == .poweredOn {
            switch BLESessionPlan.target(picked: pickedID, saved: preferredID, scanAll: scanAllDevices) {
            case .explicitPick(let id):
                if let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first {
                    trace?("EVT", "Connecting picked \(peripheral.name ?? id.uuidString)")
                    discovered[peripheral.identifier] = peripheral
                    beginPeripheralConnect(peripheral, central: central, remembered: false)
                } else {
                    trace?("EVT", "Picked device is not cached; scanning for it")
                    startScan(central, filtered: false)
                }
            case .savedDevice(let id):
                if let peripheral = central.retrievePeripherals(withIdentifiers: [id]).first {
                    trace?("EVT", "Connecting remembered \(peripheral.name ?? id.uuidString)")
                    discovered[peripheral.identifier] = peripheral
                    beginPeripheralConnect(peripheral, central: central, remembered: true)
                } else {
                    trace?("EVT", "Remembered device was not available; scanning")
                    startScan(central, filtered: !scanAllDevices)
                }
            case .scan:
                startScan(central, filtered: !scanAllDevices)
            }
        } else if central.state == .poweredOff {
            finishConnect(.failure(OBDTransportError.connectionFailed("Bluetooth is powered off.")))
        } else if central.state == .unauthorized {
            finishConnect(.failure(OBDTransportError.connectionFailed("Bluetooth is unauthorized.")))
        } else if central.state == .unsupported {
            finishConnect(.failure(OBDTransportError.connectionFailed("Bluetooth is unsupported.")))
        }
    }

    private func startScan(_ central: CBCentralManager, filtered: Bool) {
        central.stopScan()
        if filtered {
            trace?("EVT", "Scan start filter \(Self.knownServiceUUIDs.map(\.uuidString).joined(separator: ","))")
            central.scanForPeripherals(withServices: Self.knownServiceUUIDs, options: nil)
            phaseTicket += 1
            let ticket = phaseTicket
            bleQueue.asyncAfter(deadline: .now() + OBDTiming.filteredScanSeconds) { [weak self] in
                guard let self, self.connectOpen, self.phaseTicket == ticket, !self.acceptedPeripheral else { return }
                self.trace?("EVT", "Filtered scan had no match; scanning all Bluetooth devices")
                self.scanAllDevices = true
                self.onWidenedScan?()
                self.startScan(central, filtered: false)
            }
        } else {
            trace?("EVT", "Scan start with no service filter")
            central.scanForPeripherals(withServices: nil, options: nil)
            arm("open scan", seconds: 45, failure: "Timed out waiting for a picked Bluetooth device.")
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard connectOpen else { return }
        let advUUIDs = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
        let matched = AdapterCatalog.matchBLE(name: peripheral.name, serviceUUIDs: advUUIDs) != nil
        trace?("BLE", "Discovered name=\(peripheral.name ?? "?") rssi=\(RSSI) uuids=\(advUUIDs.joined(separator: ",")) matched=\(matched)")
        let device = DiscoveredBluetoothDevice(id: peripheral.identifier, name: peripheral.name ?? "Unknown", rssi: RSSI.intValue, matched: matched)
        discovered[peripheral.identifier] = peripheral
        onDeviceDiscovered?(device)
        if pickedID != nil {
            if peripheral.identifier == pickedID, !acceptedPeripheral {
                beginPeripheralConnect(peripheral, central: central, remembered: false)
            }
            return
        }
        switch BLESelectionPolicy.decide(matched: matched, scanAll: scanAllDevices) {
        case .ignore:
            return
        case .listOnly:
            trace?("EVT", "Listed \(device.name); waiting for a pick")
            return
        case .connect:
            guard !acceptedPeripheral else { return }
            beginPeripheralConnect(peripheral, central: central)
        }
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard tracks(peripheral) || preferredAttempt else { return }
        let message = "BLE connect failed \(error?.localizedDescription ?? "unknown")"
        trace?("ERR", message)
        if preferredAttempt {
            trace?("ERR", "Remembered adapter failed; scanning")
            fallBackToScan()
            return
        }
        finishConnect(.failure(error ?? OBDTransportError.connectionFailed(message)))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let cancelled = BLESessionPlan.ignoresDisconnect(cancelled: ignoredDisconnectID, event: peripheral.identifier)
        guard tracks(peripheral) || cancelled else { return }
        let message = "BLE Disconnected\(error.map { " (\($0.localizedDescription))" } ?? "")"
        trace?("ERR", message)
        if cancelled {
            ignoredDisconnectID = nil
            return
        }
        isConnected = false
        onLinkLost?(message)
        if connectFinish != nil {
            finishConnect(.failure(error ?? OBDTransportError.notConnected))
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard connectOpen, tracks(peripheral) else { return }
        ignoredDisconnectID = nil
        trace?("EVT", "Connected \(peripheral.name ?? peripheral.identifier.uuidString)")
        arm("services", seconds: OBDTiming.serviceDiscoverySeconds, failure: "Timed out discovering Bluetooth services.")
        peripheral.discoverServices(nil)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard tracks(peripheral) else { return }
        if let error {
            trace?("ERR", "Service discovery \(error.localizedDescription)")
            finishConnect(.failure(error))
            return
        }
        let services = peripheral.services ?? []
        servicesLeft = services.count
        servicePairs.removeAll()
        if services.isEmpty {
            finishConnect(.failure(OBDTransportError.connectionFailed("The adapter advertised no services.")))
            return
        }
        for service in services {
            trace?("BLE", "Service \(service.uuid.uuidString)")
            peripheral.discoverCharacteristics(nil, for: service)
        }
        arm("characteristics", seconds: OBDTiming.characteristicDiscoverySeconds, failure: "Timed out discovering Bluetooth characteristics.")
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard tracks(peripheral) else { return }
        if let error {
            trace?("ERR", "Characteristic discovery \(error.localizedDescription)")
            servicesLeft = max(0, servicesLeft - 1)
            finishCharacteristics(on: peripheral)
            return
        }
        let chars = service.characteristics ?? []
        var tx: CBCharacteristic?
        var rx: CBCharacteristic?
        for char in chars {
            trace?("BLE", "Characteristic \(char.uuid.uuidString) properties=\(Self.propertyNames(char.properties))")
            let knownChar = ["FFE1", "FFF1"].contains(char.uuid.uuidString)
            if char.properties.contains(.notify) || char.properties.contains(.indicate) {
                if rx == nil || knownChar { rx = char }
            }
            if char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse) {
                if tx == nil || knownChar { tx = char }
            }
        }
        if let tx, let rx {
            let known = Self.knownServiceUUIDs.contains { $0.uuidString == service.uuid.uuidString }
            trace?("EVT", "Candidate service \(service.uuid.uuidString) TX \(tx.uuid.uuidString) RX \(rx.uuid.uuidString)")
            servicePairs.append((known: known, service: service.uuid.uuidString, tx: tx, rx: rx))
        }
        servicesLeft = max(0, servicesLeft - 1)
        finishCharacteristics(on: peripheral)
    }

    private func finishCharacteristics(on peripheral: CBPeripheral) {
        guard servicesLeft == 0, connectOpen, !isConnected else { return }
        guard let pair = servicePairs.first(where: { $0.known }) ?? servicePairs.first else {
            finishConnect(.failure(OBDTransportError.connectionFailed("No notify and write characteristics in one service.")))
            return
        }
        txChar = pair.tx
        rxChar = pair.rx
        trace?("EVT", "Chosen TX \(pair.tx.uuid.uuidString) RX \(pair.rx.uuid.uuidString) service \(pair.service)")
        arm("notify", seconds: OBDTiming.notifySeconds, failure: "Timed out enabling Bluetooth notifications.")
        peripheral.setNotifyValue(true, for: pair.rx)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard tracks(peripheral) else { return }
        if let error {
            trace?("ERR", "Notify \(error.localizedDescription)")
            finishConnect(.failure(error))
            return
        }
        trace?("BLE", "Notify \(characteristic.uuid.uuidString) isNotifying=\(characteristic.isNotifying)")
        guard connectOpen, txChar != nil, rxChar != nil, characteristic.isNotifying, !isConnected else { return }
        notifyReady = true
        isConnected = true
        finishConnect(.success(()))
    }

    private static func propertyNames(_ properties: CBCharacteristicProperties) -> String {
        var names: [String] = []
        if properties.contains(.broadcast) { names.append("broadcast") }
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.writeWithoutResponse) { names.append("writeWithoutResponse") }
        if properties.contains(.write) { names.append("write") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.joined(separator: ",")
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard tracks(peripheral) else { return }
        if let error {
            deliverResponse(.failure(error))
            return
        }
        guard let data = characteristic.value else { return }
        let chunk = String(decoding: data, as: UTF8.self)
        ioLock.lock()
        guard acceptingResponse else {
            ioLock.unlock()
            return
        }
        let exchanged = commandExchange.ingest(chunk, now: Date())
        ioLock.unlock()
        switch exchanged {
        case .pending:
            break
        case .complete(let text):
            deliverResponse(.success(text))
        case .timedOut:
            deliverResponse(.failure(OBDTransportError.timeout))
        }
    }

    private func finishConnect(_ result: Result<Void, Error>) {
        let finish = connectFinish
        connectFinish = nil
        finish?(result)
    }

    private func deliverResponse(_ result: Result<String, Error>) {
        ioLock.lock()
        let finish = responseFinish
        acceptingResponse = false
        responseFinish = nil
        ioLock.unlock()
        finish?(result)
    }
}
#endif

#if canImport(Network)
/// Wi-Fi TCP OBD2 Transport (ELM327 Wi-Fi, Vgate Wi-Fi, KONNWEI KW902/903 at 192.168.0.10:35000).
public final class WiFiOBDTransport: OBDTransport {
    public let name: String
    public let host: String
    public let port: UInt16
    public private(set) var isConnected = false
    private var connection: NWConnection?

    public init(host: String = "192.168.0.10", port: UInt16 = 35000) {
        self.host = host
        self.port = port
        self.name = "Wi-Fi OBD2 (\(host):\(port))"
    }

    public func connect() async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw OBDTransportError.invalidEndpoint
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        self.connection = conn
        do {
            try await withVoidTimeout(
                seconds: OBDTiming.connectTimeoutSeconds,
                timeoutError: .connectionFailed("Timed out waiting for the Wi-Fi adapter to become ready.")
            ) { finish in
                conn.stateUpdateHandler = { state in
                    let decision = OBDConnectionWatch.decide(OBDConnectionWatch.phase(for: Self.event(for: state)))
                    switch decision {
                    case .keepWaiting:
                        return
                    case .connected:
                        finish(.success(()))
                    case .failed(let message):
                        finish(.failure(OBDTransportError.connectionFailed(message)))
                    }
                }
                conn.start(queue: .global(qos: .userInitiated))
            }
            conn.stateUpdateHandler = nil
            isConnected = true
        } catch {
            conn.stateUpdateHandler = nil
            conn.cancel()
            connection = nil
            isConnected = false
            throw error
        }
    }

    public func disconnect() {
        connection?.cancel()
        connection = nil
        isConnected = false
    }

    public func sendCommand(_ command: String) async throws -> String {
        guard let conn = connection, isConnected else {
            throw OBDTransportError.notConnected
        }
        let started = Date()
        let payload = Data((command + "\r").utf8)
        let budget = OBDTiming.commandTimeoutSeconds
        try await transmit(conn, payload, timeoutSeconds: budget)
        var exchange = ELMCommandExchange(timeoutSeconds: budget, startedAt: started)
        while true {
            let remaining = budget - Date().timeIntervalSince(started)
            if remaining <= 0 {
                let partial = exchange.accumulator.buffer
                if ELMResponseRecovery.containsCANFrames(partial) {
                    return partial
                }
                throw OBDTransportError.timeout
            }
            let chunk = try await receiveChunk(conn, timeoutSeconds: remaining)
            switch exchange.ingest(chunk, now: Date()) {
            case .complete(let text):
                return text
            case .timedOut:
                let partial = exchange.accumulator.buffer
                if ELMResponseRecovery.containsCANFrames(partial) {
                    return partial
                }
                throw OBDTransportError.timeout
            case .pending:
                continue
            }
        }
    }

    private func transmit(_ conn: NWConnection, _ data: Data, timeoutSeconds: TimeInterval) async throws {
        try await withVoidTimeout(seconds: timeoutSeconds) { finish in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    finish(.failure(error))
                } else {
                    finish(.success(()))
                }
            })
        }
    }

    private func receiveChunk(_ conn: NWConnection, timeoutSeconds: TimeInterval) async throws -> String {
        try await withTimeout(seconds: timeoutSeconds) { finish in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, error in
                if let error {
                    finish(.failure(error))
                    return
                }
                let text = String(decoding: data ?? Data(), as: UTF8.self)
                if text.isEmpty && isComplete {
                    finish(.failure(OBDTransportError.notConnected))
                    return
                }
                finish(.success(text))
            }
        }
    }

    private static func event(for state: NWConnection.State) -> OBDConnectionEvent {
        switch state {
        case .setup:
            return .setup
        case .waiting(let error):
            return .waiting(error.localizedDescription)
        case .preparing:
            return .preparing
        case .ready:
            return .ready
        case .failed(let error):
            return .failed(error.localizedDescription)
        case .cancelled:
            return .cancelled
        @unknown default:
            return .setup
        }
    }
}
#endif

#if canImport(ExternalAccessory) && os(iOS)
/// Serial thread that owns the ExternalAccessory streams and their run loop.
private final class MFiIOThread: Thread {
    private let lock = NSLock()
    private var jobs: [() -> Void] = []

    func enqueue(_ job: @escaping () -> Void) {
        lock.lock()
        jobs.append(job)
        lock.unlock()
    }

    override func main() {
        RunLoop.current.add(Port(), forMode: .default)
        while !isCancelled {
            lock.lock()
            let batch = jobs
            jobs.removeAll()
            lock.unlock()
            for job in batch {
                job()
            }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }
}

/// Apple MFi Classic Bluetooth Transport for OBDLink MX+ / LX (`com.obdlink.protocol`).
public final class MFiOBDTransport: OBDTransport {
    public let name = "OBDLink MX+ (MFi)"
    public private(set) var isConnected = false
    private var session: EASession?
    private let protocolString = "com.obdlink.protocol"
    private let ioThread = MFiIOThread()

    public init() {
        ioThread.start()
    }

    deinit {
        session?.inputStream?.close()
        session?.outputStream?.close()
        session = nil
        ioThread.cancel()
    }

    public func connect() async throws {
        let accessories = EAAccessoryManager.shared().connectedAccessories
        guard let acc = accessories.first(where: { $0.protocolStrings.contains(protocolString) }) else {
            throw OBDTransportError.adapterNotFound
        }
        try await withVoidTimeout(
            seconds: OBDTiming.connectTimeoutSeconds,
            timeoutError: .adapterNotFound
        ) { finish in
            self.ioThread.enqueue {
                guard let eaSession = EASession(accessory: acc, forProtocol: self.protocolString),
                      let input = eaSession.inputStream,
                      let output = eaSession.outputStream else {
                    finish(.failure(OBDTransportError.adapterNotFound))
                    return
                }
                input.schedule(in: .current, forMode: .default)
                output.schedule(in: .current, forMode: .default)
                input.open()
                output.open()
                self.session = eaSession
                self.isConnected = true
                finish(.success(()))
            }
        }
    }

    public func disconnect() {
        isConnected = false
        ioThread.enqueue { [weak self] in
            self?.session?.inputStream?.close()
            self?.session?.outputStream?.close()
            self?.session = nil
        }
    }

    public func sendCommand(_ command: String) async throws -> String {
        guard isConnected else { throw OBDTransportError.notConnected }
        let bytes = Array((command + "\r").utf8)
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            self.ioThread.enqueue {
                guard let out = self.session?.outputStream, let inp = self.session?.inputStream else {
                    cont.resume(throwing: OBDTransportError.notConnected)
                    return
                }
                let deadline = Date().addingTimeInterval(OBDTiming.commandTimeoutSeconds)
                var offset = 0
                while offset < bytes.count {
                    if Date() >= deadline {
                        cont.resume(throwing: OBDTransportError.timeout)
                        return
                    }
                    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
                    guard out.hasSpaceAvailable else { continue }
                    let remaining = bytes[offset...]
                    let written = remaining.withUnsafeBytes { raw -> Int in
                        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                        return out.write(base, maxLength: bytes.count - offset)
                    }
                    if written <= 0 {
                        cont.resume(throwing: OBDTransportError.connectionFailed("MFi write failed."))
                        return
                    }
                    offset += written
                }

                var exchange = ELMCommandExchange(startedAt: Date())
                var scratch = [UInt8](repeating: 0, count: 1024)
                while true {
                    if Date() >= deadline {
                        let partial = exchange.accumulator.buffer
                        if ELMResponseRecovery.containsCANFrames(partial) {
                            cont.resume(returning: partial)
                        } else {
                            cont.resume(throwing: OBDTransportError.timeout)
                        }
                        return
                    }
                    RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
                    guard inp.hasBytesAvailable else { continue }
                    let readCount = inp.read(&scratch, maxLength: scratch.count)
                    if readCount < 0 {
                        cont.resume(throwing: OBDTransportError.connectionFailed("MFi read failed."))
                        return
                    }
                    guard readCount > 0 else { continue }
                    let chunk = String(bytes: scratch.prefix(readCount), encoding: .utf8) ?? ""
                    switch exchange.ingest(chunk, now: Date()) {
                    case .complete(let text):
                        cont.resume(returning: text)
                        return
                    case .timedOut:
                        let partial = exchange.accumulator.buffer
                        if ELMResponseRecovery.containsCANFrames(partial) {
                            cont.resume(returning: partial)
                        } else {
                            cont.resume(throwing: OBDTransportError.timeout)
                        }
                        return
                    case .pending:
                        continue
                    }
                }
            }
        }
    }
}
#endif

@MainActor
public final class GitLeafViewModel: ObservableObject {
    @Published public var selectedGeneration: LeafGeneration = .ze1_40
    @Published public var selectedAdapter: AdapterSpec?
    @Published public var isConnected: Bool = false
    @Published public var isPolling: Bool = false
    @Published public var adapterTier: AdapterTier = .stnPro
    @Published public var adapterWarning: String? = nil
    @Published public var latencyMs: Int = 0
    @Published public var readOnlySafeMode: Bool = true
    @Published public var elevationGainM: Double = 0.0
    @Published public var wifiHost: String = "192.168.0.10"
    @Published public var wifiPort: String = "35000"
    @Published public var widenedScanOpen = false
    @Published public var offerBluetoothSettings = false
    @Published public var adapterLog = AdapterLog()
    public var connectAttempt = 0
    @Published public var scanAllBluetooth = false
    @Published public var hasSavedBluetoothAdapter = false
    static let savedBLEPeripheralKey = "gitleaf_last_ble_peripheral"
    @Published public var nearbyDevices: [DiscoveredBluetoothDevice] = []
    @Published public var showLog = false
    @Published public var logEntryCount = 0
    @Published public var cockpitState: CockpitConnectionState = .idle
    @Published public var demoEnabled = false

    public var rawLogText: String { adapterLog.tail(300) }

    public func clearAdapterLog() {
        adapterLog = AdapterLog()
        logEntryCount = 0
    }

    public func exportLogURL(redactAdapterName: Bool) -> URL {
        let info = AppBuildInfo.current
        let redactor = LogRedactor(redactAdapterName: redactAdapterName, adapterName: selectedAdapter?.displayName ?? "")
        let header = AdapterLogExport.header(
            info: info,
            iosVersion: deviceSystemVersion,
            deviceModel: deviceModelName,
            adapterName: redactor.redact(selectedAdapter?.displayName ?? "—"),
            tier: adapterTier.rawValue,
            state: cockpitState.rawValue,
            generation: selectedGeneration.displayName,
            ati: store.lastATI,
            at1: store.lastAT1,
            capturedAt: Date(),
            events: adapterLog.marks
        )
        let body = adapterLog.rendered(redactor: redactor)
        let name = AdapterLogExport.fileName(date: Date(), version: info.marketingVersion, commit: info.gitCommit)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? AdapterLogExport.document(header: header, body: body).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private var deviceSystemVersion: String {
        #if canImport(UIKit)
        return UIDevice.current.systemVersion
        #else
        return "—"
        #endif
    }

    private var deviceModelName: String {
        #if canImport(UIKit)
        return UIDevice.current.model
        #else
        return "—"
        #endif
    }
    public var readout: CockpitReadout { store.readout(generation: selectedGeneration) }
    public var lastATIReply: String { store.lastATI }
    public var lastAT1Reply: String { store.lastAT1 }

    @Published public var battery: LeafBatterySummary?
    @Published public var cells: LeafCellPack?
    @Published public var temps: LeafThermistors?
    @Published public var tpms: LeafTPMS?
    @Published public var vcm: LeafVCMState?
    @Published public var signals = DecodedVehicle()
    @Published public var dtcs: [DTCEntry] = []
    @Published public var dtcRead: DTCReadResult = .notRead

    @Published public var sohHistory: [SOHSnapshot] = []
    @Published public var trips: [TripRecord] = []
    @Published public var isRecordingTrip: Bool = false
    private var activeTripStartDate: Date?
    private var activeTripStartSoc: Double = 0
    private var activeTripStartKwh: Double?
    private var activeTripStartOdometer: Int?
    private var activeTripStartedInDemo = false
    private var hasLiveBattery = false
    private var pollTail: Task<Void, Never>?
    private var pollCommands = 0
    private var pollTimeouts = 0
    private var lastATRV: Date?
    private var lastLogUI = Date.distantPast
    private var logFlush: Task<Void, Never>?

    private let simulator = VirtualLeafTransport()
    private let store = TelemetryStore(savedAdapterID: UserDefaults.standard.string(forKey: AdapterSelectionStore.defaultsKey))
    private var activeTransport: OBDTransport?
    #if canImport(CoreBluetooth)
    private var liveBLE: BLEOBDTransport?
    #endif
    private var pollingTask: Task<Void, Never>?
    private let interlock = SafetyInterlock()
    private let assembler = ISOTPAssembler()
    private var demoTick: Int = 0

    private var isRealAdapterConnected: Bool {
        activeTransport != nil && !(activeTransport is VirtualLeafTransport)
    }

    private let sohStoreKey = "gitleaf_soh_history_v1"
    private let tripStoreKey = "gitleaf_trip_history_v1"

    public init() {
        selectedAdapter = AdapterCatalog.all.first { $0.id == store.selectedAdapterID }
        hasSavedBluetoothAdapter = UserDefaults.standard.string(forKey: Self.savedBLEPeripheralKey) != nil
        syncStore()
        loadPersistedHistory()
        appendTrace("EVT", "App start \(AppBuildInfo.current.logHeader)")
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appendTrace("EVT", "SCREEN locked") }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.appendTrace("EVT", "SCREEN unlocked") }
        }
        #endif
        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.store.tick()
                self?.syncStore()
            }
        }
    }

    private func syncStore() {
        let previousState = cockpitState
        publish(store.state, to: \.cockpitState)
        if previousState != store.state {
            appendTrace("EVT", "state \(previousState.rawValue) -> \(store.state.rawValue)")
        }
        publish(store.demoEnabled, to: \.demoEnabled)
        publish(store.battery, to: \.battery)
        publish(store.cells, to: \.cells)
        publish(store.temps, to: \.temps)
        publish(store.tpms, to: \.tpms)
        publish(store.vcm, to: \.vcm)
        publish(store.signals, to: \.signals)
        publish(store.dtcs, to: \.dtcs)
        publish(store.dtcRead, to: \.dtcRead)
        hasLiveBattery = CockpitStateMachine.countsAsLive(store.state)
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = IdleTimerPolicy.shouldDisable(store.state)
        #endif
    }

    public func noteScenePhase(_ name: String) {
        appendTrace("EVT", SceneLog.line(for: name))
    }

    private func publish<T: Equatable>(_ value: T, to keyPath: ReferenceWritableKeyPath<GitLeafViewModel, T>) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    private func loadPersistedHistory() {
        let persistedSOH: [SOHSnapshot]?
        if let data = UserDefaults.standard.data(forKey: sohStoreKey) {
            persistedSOH = try? JSONDecoder().decode([SOHSnapshot].self, from: data)
        } else {
            persistedSOH = nil
        }
        self.sohHistory = SOHHistoryLoader.initial(persisted: persistedSOH)
        if let data = UserDefaults.standard.data(forKey: tripStoreKey),
           let decoded = try? JSONDecoder().decode([TripRecord].self, from: data) {
            self.trips = decoded
        }
    }

    private func persistHistory() {
        let durableSOH = sohHistory.filter(\.fromLiveAdapter)
        let durableTrips = trips.filter(\.fromLiveAdapter)
        if let data = try? JSONEncoder().encode(durableSOH) {
            UserDefaults.standard.set(data, forKey: sohStoreKey)
        }
        if let data = try? JSONEncoder().encode(durableTrips) {
            UserDefaults.standard.set(data, forKey: tripStoreKey)
        }
    }

    public func logSOHSnapshot() {
        let decision = SOHSnapshotPolicy.decide(
            isLive: cockpitState == .live && !demoEnabled,
            sohPct: battery?.sohPct,
            hxPct: battery?.hxPct,
            ahr: battery?.ahr,
            packTempC: temps?.avgC,
            odometerKm: signals.odometerKm
        )
        switch decision {
        case .notLive:
            store.notePollProblem(SOHSnapshotPolicy.notLiveMessage)
        case .missingFields:
            store.notePollProblem(SOHSnapshotPolicy.missingMessage)
        case .saved(let snap):
            sohHistory.append(snap)
            persistHistory()
            store.notePollProblem(SOHSnapshotPolicy.savedMessage)
        }
        syncStore()
    }

    public func toggleTripRecording() {
        if isRecordingTrip {
            finishActiveTrip()
        } else {
            activeTripStartDate = Date()
            activeTripStartSoc = battery?.realSocPct ?? 0
            activeTripStartKwh = battery?.remainingKwh
            activeTripStartedInDemo = demoEnabled
            activeTripStartOdometer = (!activeTripStartedInDemo && signals.odometerKnown) ? signals.odometerKm : nil
            isRecordingTrip = true
        }
    }

    private func finishActiveTrip() {
        let endedAt = Date()
        let startedAt = activeTripStartDate ?? endedAt
        guard let battery else {
            isRecordingTrip = false
            activeTripStartedInDemo = false
            return
        }
        let outcome = TripClose.close(
            startedInDemo: activeTripStartedInDemo,
            endingInDemo: demoEnabled,
            startedAt: startedAt,
            endedAt: endedAt,
            startSocPct: activeTripStartSoc,
            endSocPct: battery.realSocPct,
            startRemainingKwh: activeTripStartKwh,
            endRemainingKwh: battery.remainingKwh,
            startOdometerKm: activeTripStartOdometer,
            endOdometerKm: signals.odometerKm,
            ambientTempC: signals.ambientTempC,
            odometerAvailable: signals.odometerKnown && activeTripStartOdometer != nil
        )
        isRecordingTrip = false
        activeTripStartedInDemo = false
        switch outcome {
        case .discardMixedSources:
            store.notePollProblem("Trip discarded so demo data is not mixed into live history.")
            syncStore()
        case .saved(let record):
            trips.insert(record, at: 0)
            if TelemetryPersistencePolicy.shouldPersistToHistory(
                sourceIsLiveAdapter: record.fromLiveAdapter,
                realAdapterActive: !demoEnabled && isRealAdapterConnected
            ) {
                persistHistory()
            }
        }
    }

    public func disconnect() {
        if isRecordingTrip {
            finishActiveTrip()
        }
        pollingTask?.cancel()
        pollingTask = nil
        activeTransport?.disconnect()
        activeTransport = nil
        #if canImport(CoreBluetooth)
        liveBLE = nil
        #endif
        isConnected = false
        isPolling = false
        adapterWarning = nil
        store.disconnect()
        syncStore()
    }

    private func invalidateSimulatedVehicleState() {
        hasLiveBattery = false
        vcm = nil
        signals = DecodedVehicle()
    }

    public func setDemoEnabled(_ enabled: Bool) async {
        if enabled {
            disconnect()
            store.setDemoEnabled(true)
            let snap = simulator.sampleSnapshot(generation: selectedGeneration)
            store.replaceDemo(battery: snap.0, cells: snap.1, temps: snap.2, tpms: snap.3, vcm: snap.4, dtcs: snap.5)
            syncStore()
            try? await simulator.connect()
            activeTransport = simulator
            isConnected = true
            adapterTier = .stnPro
            adapterWarning = nil
            appendTrace("EVT", "Demo enabled")
            syncStore()
        } else {
            appendTrace("EVT", "Demo disabled")
            disconnect()
        }
    }

    public func connectDemo() async {
        await setDemoEnabled(true)
    }

    public func forgetSavedAdapter() {
        UserDefaults.standard.removeObject(forKey: Self.savedBLEPeripheralKey)
        hasSavedBluetoothAdapter = false
        appendTrace("EVT", "Forgot saved Bluetooth adapter")
    }

    public func connectDiscovered(_ id: UUID) {
        let name = nearbyDevices.first { $0.id == id }?.name ?? id.uuidString
        appendTrace("EVT", "picked \(name)")
        #if canImport(CoreBluetooth)
        if liveBLE?.tryChoose(id) == true { return }
        Task { await connectBLE(scanAll: false, savedID: nil, pickedID: id, resetList: false, freshAttempt: true) }
        #endif
    }

    private func connectBLE(scanAll: Bool, savedID: UUID?, pickedID: UUID?, resetList: Bool, freshAttempt: Bool) async {
        #if canImport(CoreBluetooth)
        if freshAttempt {
            disconnect()
            connectAttempt += 1
            adapterLog.markConnectAttempt(connectAttempt)
            store.beginScan()
            syncStore()
        }
        if resetList { nearbyDevices = [] }
        let ble = BLEOBDTransport()
        liveBLE = ble
        ble.trace = { [weak self] kind, text in
            Task { @MainActor in self?.appendTrace(kind, text) }
        }
        ble.onDeviceDiscovered = { [weak self] device in
            Task { @MainActor in
                guard let self else { return }
                if let index = self.nearbyDevices.firstIndex(where: { $0.id == device.id }) {
                    self.nearbyDevices[index] = device
                } else {
                    self.nearbyDevices.append(device)
                }
            }
        }
        ble.onWidenedScan = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.widenedScanOpen = true
                self.store.notePollProblem("Tap your adapter in the list")
                self.syncStore()
            }
        }
        ble.onLinkLost = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.pollingTask?.cancel()
                self.pollingTask = nil
                self.isConnected = false
                self.isPolling = false
                self.activeTransport = nil
                self.store.failConnection()
                self.syncStore()
            }
        }
        do {
            store.beginConnect()
            syncStore()
            appendTrace("EVT", "Connecting BLE \(selectedAdapter?.displayName ?? "adapter")")
            try await ble.open(scanAll: scanAll, savedID: savedID, pickedID: pickedID)
            activeTransport = ble
            isConnected = true
            store.beginInitialize()
            syncStore()
            ble.commandTimeout = OBDTiming.firstATZSeconds
            try await initializeELM327(on: ble)
            ble.commandTimeout = OBDTiming.commandTimeoutSeconds
            store.markReady()
            if let id = ble.connectedIdentifier() {
                UserDefaults.standard.set(id.uuidString, forKey: Self.savedBLEPeripheralKey)
                hasSavedBluetoothAdapter = true
                appendTrace("EVT", "Saved Bluetooth adapter after setup")
            }
            syncStore()
            startLivePolling()
        } catch {
            reportConnectFailure(error)
        }
        #endif
    }

    private func reportConnectFailure(_ error: Error) {
        let reason = ConnectFailureReason.from(error: error)
        appendTrace("ERR", error.localizedDescription)
        offerBluetoothSettings = reason.opensSettings
        widenedScanOpen = false
        store.failConnection(keeping: reason.hint)
        syncStore()
        activeTransport = nil
        isConnected = false
    }

    public func connectSelectedAdapter() async {
        let selectedAdapter = ConnectSelection.adapter(selected: selectedAdapter)
        self.selectedAdapter = selectedAdapter
        offerBluetoothSettings = false
        widenedScanOpen = false
        disconnect()
        store.rememberAdapter(id: selectedAdapter.id)
        UserDefaults.standard.set(selectedAdapter.id, forKey: AdapterSelectionStore.defaultsKey)
        connectAttempt += 1
        adapterLog.markConnectAttempt(connectAttempt)
        store.beginScan()
        syncStore()
        switch selectedAdapter.transport {
        case .virtual:
            await connectDemo()
        case .ble:
            let saved = scanAllBluetooth ? nil : UserDefaults.standard.string(forKey: Self.savedBLEPeripheralKey).flatMap(UUID.init(uuidString:))
            await connectBLE(scanAll: scanAllBluetooth, savedID: saved, pickedID: nil, resetList: true, freshAttempt: false)
        case .wifiTCP:
            #if canImport(Network)
            let parsedPort = UInt16(wifiPort) ?? (selectedAdapter.wifiPort ?? 35000)
            let wifi = WiFiOBDTransport(
                host: wifiHost.isEmpty ? (selectedAdapter.wifiHost ?? "192.168.0.10") : wifiHost,
                port: parsedPort
            )
            do {
                store.beginConnect()
                syncStore()
                try await wifi.connect()
                activeTransport = wifi
                isConnected = true
                store.beginInitialize()
                syncStore()
                try await initializeELM327(on: wifi)
                store.markReady()
                syncStore()
                startLivePolling()
            } catch {
                reportConnectFailure(error)
            }
            #endif
        case .mfiEA:
            #if canImport(ExternalAccessory) && os(iOS)
            let mfi = MFiOBDTransport()
            do {
                store.beginConnect()
                syncStore()
                try await mfi.connect()
                activeTransport = mfi
                isConnected = true
                store.beginInitialize()
                syncStore()
                try await initializeELM327(on: mfi)
                store.markReady()
                syncStore()
                startLivePolling()
            } catch {
                reportConnectFailure(error)
            }
            #else
            store.notePollProblem("MFi ExternalAccessory is supported on physical iOS devices.")
            syncStore()
            #endif
        }
    }

    private func initializeELM327(on transport: OBDTransport) async throws {
        do {
            _ = try await sendLogged(transport, "ATZ")
        } catch {
            throw OBDTransportError.connectionFailed("Timed out waiting for the first ATZ.")
        }
        try await Task.sleep(nanoseconds: 800_000_000)
        for cmd in ["ATE0", "ATL0", "ATS0", "ATH1", "ATSP6", "ATCAF0"] {
            _ = try await sendLogged(transport, cmd)
        }
        for cmd in ["ATAT1", "ATAL", "ATST96", "AT@1", "AT@2", "ATDPN", "ATRV"] {
            if let reply = await tryCommand(transport, cmd) {
                store.noteIdentity(command: cmd, response: reply)
            }
        }
        let elm = try await sendLogged(transport, "ATI")
        store.noteIdentity(command: "ATI", response: elm)
        let stn = (await tryCommand(transport, "STI")) ?? "?"
        let fcsh = (await tryCommand(transport, "ATFCSH 79B")) ?? "?"
        // STmin 0. If a field log shows BUFFER FULL after 21 61 or 21 02, fall back to
        // ATFCSD 30 00 05 through 30 00 0A (5–10 ms between consecutive frames).
        let fcsd = (await tryCommand(transport, "ATFCSD 30 00 00")) ?? "?"
        let fcsm = (await tryCommand(transport, "ATFCSM1")) ?? "?"
        if stn.uppercased().contains("STN") && !stn.contains("?") {
            adapterTier = .stnPro
        } else if !fcsh.contains("?") && !fcsd.contains("?") && !fcsm.contains("?") && !elm.uppercased().contains("V2.1") {
            adapterTier = .elm327v15
        } else {
            adapterTier = .elm327CloneV21
        }
        adapterWarning = AdapterPollSchedule.cloneWarning(for: adapterTier)
        appendTrace("EVT", "Adapter tier \(adapterTier.rawValue)")
        syncStore()
    }

    public func startLivePolling() {
        pollingTask?.cancel()
        isPolling = true
        adapterLog.finishPreamble()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected else { break }
                await self.pollOnce()
                let interval = AdapterPollSchedule.intervalSeconds(for: self.adapterTier)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    private func pollOnce() async {
        let previous = pollTail
        let next = Task { @MainActor [weak self] in
            _ = await previous?.value
            await self?.performPoll()
        }
        pollTail = next
        await next.value
    }

    private func performPoll() async {
        guard let transport = activeTransport else { return }
        if transport is VirtualLeafTransport {
            guard !isRealAdapterConnected else { return }
            demoTick += 1
            let snap = simulator.sampleSnapshot(generation: selectedGeneration)
            let waveKw = DemoLeafSnapshot.wavePowerKw(tick: demoTick)
            let base = snap.0
            guard let current = activeTransport, current === transport, !isRealAdapterConnected else { return }
            let waved = LeafBatterySummary(
                packVoltageV: base.packVoltageV,
                packCurrentA: DemoLeafSnapshot.currentAmps(powerKw: waveKw, packVoltageV: base.packVoltageV),
                powerKw: waveKw,
                hxPct: base.hxPct,
                realSocPct: base.realSocPct,
                dashSocPct: base.dashSocPct,
                ahr: base.ahr,
                sohPct: base.sohPct,
                gids: base.gids,
                remainingKwh: base.remainingKwh,
                qcCount: base.qcCount,
                l1L2Count: base.l1L2Count
            )
            store.replaceDemo(battery: waved, cells: snap.1, temps: snap.2, tpms: snap.3, vcm: snap.4, dtcs: snap.5)
            self.latencyMs = DemoLeafSnapshot.latencyMs(tick: demoTick)
            syncStore()
            return
        }

        let start = Date()
        pollCommands = 0
        pollTimeouts = 0
        lastPollFailed = false
        var sawLive = false
        store.beginPoll()

        if await selectECU(transport, header: "79B") {
            if let rawG1 = await queryISO(transport, "21 01") {
                store.ingest(result: .success(rawG1))
                appendTrace("EVT", LeafCANParser.describePollReply(command: "21 01", raw: rawG1, expectedRxID: 0x7BB))
                if store.battery != nil { sawLive = true }
            } else {
                store.ingest(result: .failure(OBDTransportError.timeout))
            }

            if selectedGeneration == .ze1_40 || selectedGeneration == .ze1_62 {
                if let rawG61 = await queryISO(transport, "21 61") {
                    appendTrace("EVT", LeafCANParser.describePollReply(command: "21 61", raw: rawG61, expectedRxID: 0x7BB))
                    if let g61 = try? assembler.assemble(rawELMResponse: rawG61, expectedRxID: 0x7BB),
                       let extended = LeafCANParser.decodeLBCGroup61(g61) {
                        store.mergeGroup61(hxPct: extended.hxPct, sohPct: extended.sohPct)
                    } else {
                        store.noteGroup61Missed()
                    }
                } else {
                    store.noteGroup61Missed()
                }
            }

            let shunts: [Bool]
            if let rawG6 = await queryISO(transport, "21 06"),
               let g6Bytes = try? assembler.assemble(rawELMResponse: rawG6, expectedRxID: 0x7BB) {
                appendTrace("EVT", LeafCANParser.describePollReply(command: "21 06", raw: rawG6, expectedRxID: 0x7BB))
                shunts = LeafCANParser.decodeLBCGroup6Shunts(g6Bytes)
            } else {
                shunts = []
            }

            if let rawG2 = await queryISO(transport, "21 02"),
               let g2Bytes = try? assembler.assemble(rawELMResponse: rawG2, expectedRxID: 0x7BB),
               let cellPack = LeafCANParser.decodeLBCGroup2Cells(g2Bytes, shunts: shunts) {
                appendTrace("EVT", LeafCANParser.describePollReply(command: "21 02", raw: rawG2, expectedRxID: 0x7BB))
                store.applyCells(cellPack)
                sawLive = true
            }

            if let rawG4 = await queryISO(transport, "21 04"),
               let g4Bytes = try? assembler.assemble(rawELMResponse: rawG4, expectedRxID: 0x7BB),
               let therm = LeafCANParser.decodeLBCGroup4Temps(g4Bytes) {
                appendTrace("EVT", LeafCANParser.describePollReply(command: "21 04", raw: rawG4, expectedRxID: 0x7BB))
                store.applyTemps(therm)
                sawLive = true
            }

            if let rawDTC = await queryISO(transport, "19 02 FF"),
               let dtcBytes = try? assembler.assemble(rawELMResponse: rawDTC, expectedRxID: 0x7BB) {
                store.noteDTCRead(DTCReadResult.interpret(dtcBytes, ecu: "LBC"))
            } else {
                store.noteDTCRead(.notRead)
            }
        } else {
            store.ingest(result: .failure(OBDTransportError.timeout))
        }

        if await selectECU(transport, header: "745") {
            if let rawTPMS = await queryISO(transport, "21 0E"),
               let tpmsBytes = try? assembler.assemble(rawELMResponse: rawTPMS, expectedRxID: 0x765),
               LeafCANParser.decodeTPMS(tpmsBytes) != nil {
                appendTrace("EVT", LeafCANParser.describePollReply(command: "21 0E", raw: rawTPMS, expectedRxID: 0x765))
                store.ingest(result: .success(rawTPMS))
                sawLive = true
            }
        }

        if await pollVehicleState(on: transport) {
            sawLive = true
        }

        if sawLive {
            self.latencyMs = max(1, Int(Date().timeIntervalSince(start) * 1000))
        }
        await readATRV(on: transport)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        appendTrace("EVT", PollTimingLog.cycle(milliseconds: elapsed, commands: pollCommands, timeouts: pollTimeouts))
        syncStore()
    }

    private func readATRV(on transport: OBDTransport) async {
        let now = Date()
        guard ATRVSchedule.isDue(lastAt: lastATRV, now: now) else { return }
        lastATRV = now
        let ble = transport as? BLEOBDTransport
        let previous = ble?.commandTimeout
        ble?.commandTimeout = 2
        defer { if let previous { ble?.commandTimeout = previous } }
        guard let reply = await tryCommand(transport, "ATRV", recordTimeout: false),
              let line = ATRVSchedule.logLine(reply: reply) else { return }
        appendTrace("EVT", line)
    }

    private var lastPollFailed = false

    private func sendLogged(_ transport: OBDTransport, _ command: String, recordTimeout: Bool = true) async throws -> String {
        pollCommands += 1
        let started = Date()
        appendTrace("TX", command)
        do {
            let response = try await transport.sendCommand(command)
            appendRXLines(response)
            let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            appendTrace("EVT", PollTimingLog.command(name: command, milliseconds: milliseconds))
            return response
        } catch {
            if recordTimeout { pollTimeouts += 1 }
            appendTrace("RX", "ERROR \(error.localizedDescription)")
            throw error
        }
    }

    private func tryCommand(_ transport: OBDTransport, _ command: String, recordTimeout: Bool = true) async -> String? {
        try? await sendLogged(transport, command, recordTimeout: recordTimeout)
    }

    private func query(_ transport: OBDTransport, _ command: String) async -> String? {
        do {
            return try await sendLogged(transport, command)
        } catch {
            notePollFailure(error)
            return nil
        }
    }

    private func selectECU(_ transport: OBDTransport, header: String) async -> Bool {
        guard await query(transport, "ATSH \(header)") != nil else { return false }
        _ = await tryCommand(transport, "ATFCSH \(header)")
        return true
    }

    /// Send an ISO-TP request with the PCI length byte, then a software flow-control frame when the clone only returned the first frame.
    private func queryISO(_ transport: OBDTransport, _ dataHex: String) async -> String? {
        guard let first = await query(transport, LeafELMFraming.pciPrefixed(dataHex)) else { return nil }
        guard LeafELMFraming.needsSoftwareFlowControl(first) else { return first }
        guard let rest = await query(transport, LeafELMFraming.flowControl) else { return first }
        return first + "\r" + rest
    }

    private func notePollFailure(_ error: Error) {
        lastPollFailed = true
        let message = hasLiveBattery
            ? "Poll error: \(error.localizedDescription)"
            : "Waiting for car data — \(error.localizedDescription)"
        store.notePollProblem(message)
        syncStore()
    }

    func markEvent(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        adapterLog.addMark(trimmed)
        noteLogAppended()
    }

    private func appendTrace(_ direction: String, _ text: String) {
        let kind = AdapterLogKind(rawValue: direction) ?? .evt
        adapterLog.append(kind: kind, text: text, now: Date())
        noteLogAppended()
    }

    /// The buffer keeps every line. The published count updates at most twice a second.
    private func noteLogAppended() {
        let now = Date()
        if now.timeIntervalSince(lastLogUI) >= 0.5 {
            logEntryCount = adapterLog.appendSerial
            lastLogUI = now
        }
        logFlush?.cancel()
        logFlush = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.logEntryCount = self.adapterLog.appendSerial
            self.lastLogUI = Date()
        }
    }

    private func appendRXLines(_ text: String) {
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if lines.isEmpty {
            appendTrace("RX", text)
        } else {
            for line in lines {
                appendTrace("RX", line)
            }
        }
    }

    /// VCM speed, gear, and ambient (`0x797`), plus cluster odometer (`0x743`).
    private func pollVehicleState(on transport: OBDTransport) async -> Bool {
        var decoded = DecodedVehicle()
        var updated = false

        if await selectECU(transport, header: "797") {
            if let raw = await queryISO(transport, LeafVehicleQuery.gear),
               let bytes = try? assembler.assemble(rawELMResponse: raw, expectedRxID: LeafVehicleQuery.vcmRxID),
               let gear = LeafCANParser.decodeVCMGear(bytes) {
                decoded.gear = gear
                updated = true
            }
            if let raw = await queryISO(transport, LeafVehicleQuery.speed),
               let bytes = try? assembler.assemble(rawELMResponse: raw, expectedRxID: LeafVehicleQuery.vcmRxID),
               let speed = LeafCANParser.decodeVCMSpeedKmh(bytes) {
                decoded.speedKmh = speed
                updated = true
            }
            if let raw = await queryISO(transport, LeafVehicleQuery.ambient),
               let bytes = try? assembler.assemble(rawELMResponse: raw, expectedRxID: LeafVehicleQuery.vcmRxID),
               let ambient = LeafCANParser.decodeVCMAmbientC(bytes) {
                decoded.ambientTempC = ambient
                updated = true
            }
        }

        if await selectECU(transport, header: "743"),
           let raw = await queryISO(transport, LeafVehicleQuery.odometer),
           let bytes = try? assembler.assemble(rawELMResponse: raw, expectedRxID: LeafVehicleQuery.meterRxID),
           let kilometers = LeafCANParser.decodeOdometerKm(bytes) {
            decoded.odometerKm = kilometers
            updated = true
        }

        if updated {
            store.mergeVehicle(decoded)
        }
        return updated
    }

    public func refreshTelemetry() {
        if demoEnabled {
            store.setDemoEnabled(true)
            let snap = simulator.sampleSnapshot(generation: selectedGeneration)
            store.replaceDemo(battery: snap.0, cells: snap.1, temps: snap.2, tpms: snap.3, vcm: snap.4, dtcs: snap.5)
            syncStore()
        } else if isRealAdapterConnected {
            Task { await self.pollOnce() }
        }
    }

    public func executeServiceCommand(_ command: ServiceCommandType, confirmed: Bool) async -> Result<String, Error> {
        #if DEBUG
        do {
            guard isConnected else {
                return .failure(OBDTransportError.notConnected)
            }
            let (txID, bytes) = try interlock.authorize(
                command: command,
                vcm: vcm ?? LeafVCMState(speedKmh: 0, gear: "?", ambientTempC: 0, odometerKm: 0, climateKw: 0),
                readOnlyMode: readOnlySafeMode,
                userConfirmed: confirmed
            )
            let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
            guard let transport = activeTransport else {
                return .failure(OBDTransportError.notConnected)
            }
            _ = try await sendLogged(transport, String(format: "ATSH %03X", txID))
            let reply = try await sendLogged(transport, LeafELMFraming.pciPrefixed(hex))
            if ServiceReply.isNegative(reply) {
                return .failure(ServiceCommandsDisabled.refused)
            }
            await pollOnce()
            return .success("\(command.controlTitle) completed safely.")
        } catch {
            return .failure(error)
        }
        #else
        return .failure(ServiceCommandsDisabled.disabled)
        #endif
    }
}
