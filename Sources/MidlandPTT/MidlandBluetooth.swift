// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
#if canImport(CoreBluetooth) && canImport(Combine)
import Foundation
import CoreBluetooth
import Combine

/// Main-queue, user-selected diagnostic GATT transport. No radio commands are sent.
/// The host must own TX interlocks; these callbacks are not permission to transmit.
public final class MidlandBluetooth: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    public struct Candidate: Identifiable, Equatable {
        public let id: UUID
        public let name: String
    }
    @Published public private(set) var devices: [Candidate] = []
    @Published public private(set) var status = "Bluetooth not started"
    @Published public private(set) var connected = false
    @Published public private(set) var verified = false
    @Published public private(set) var pressed = false
    @Published public private(set) var lastPacket = "—"
    @Published public var reversed = false {
        didSet { invalidate(); verified = false }
    }
    public var onEdge: ((MidlandGAIA.Edge) -> Void)?
    public var onInvalidated: (() -> Void)?
    private var central: CBCentralManager?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var command: CBCharacteristic?
    private var response: CBCharacteristic?
    private var data: CBCharacteristic?
    private var pending = Set<CBUUID>()
    private var subscriptionStarted = false
    private var timeout: DispatchWorkItem?
    private var holdTimeout: DispatchWorkItem?

    public override init() { super.init() }

    public func scan() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else if central?.state == .poweredOn {
            startScan()
        }
    }
    private func startScan() {
        guard peripheral == nil else { return }
        devices = []
        discovered = [:]
        status = "Scanning for nearby Bluetooth accessories"
        // Service advertising is not established. Discover all, let user choose.
        central?.scanForPeripherals(withServices: nil, options: nil)
    }
    public func connect(_ id: UUID) {
        guard let target = discovered[id], peripheral == nil, central?.state == .poweredOn else { return }
        central?.stopScan()
        peripheral = target
        target.delegate = self
        status = "Connecting to " + (target.name ?? "accessory")
        let task = DispatchWorkItem { [weak self] in
            guard let self = self, !self.subscriptionStarted else { return }
            self.disconnect()
            self.status = "GAIA discovery timed out"
        }
        timeout = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: task)
        central?.connect(target, options: nil)
    }
    public func disconnect() {
        central?.stopScan()
        let old = peripheral
        reset()
        if let old = old { central?.cancelPeripheralConnection(old) }
        status = "Disconnected"
    }
    private func invalidate() {
        holdTimeout?.cancel()
        holdTimeout = nil
        if pressed { pressed = false; onEdge?(.up) }
        onInvalidated?()
    }
    private func reset() {
        invalidate()
        timeout?.cancel()
        timeout = nil
        peripheral = nil
        command = nil
        response = nil
        data = nil
        pending = []
        subscriptionStarted = false
        connected = false
        verified = false
    }
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { startScan() }
        else { reset(); status = "Bluetooth unavailable (state \(central.state.rawValue))" }
    }
    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let name = name, !name.isEmpty else { return }
        discovered[peripheral.identifier] = peripheral
        if !devices.contains(where: { $0.id == peripheral.identifier }) {
            devices.append(Candidate(id: peripheral.identifier, name: name))
        }
    }
    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        status = "Discovering GAIA services"
        peripheral.discoverServices(nil)
    }
    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        reset(); status = "Connection failed"
    }
    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        reset(); status = "Bluetooth disconnected"
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let services = peripheral.services, !services.isEmpty else {
            disconnect(); status = "No GATT services"; return
        }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, error == nil, command == nil else { return }
        guard let c = service.characteristics?.first(where: { $0.uuid == CBUUID(string: MidlandGAIA.commandUUID) }),
              let r = service.characteristics?.first(where: { $0.uuid == CBUUID(string: MidlandGAIA.responseUUID) }) else { return }
        guard c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse),
              r.properties.contains(.notify) || r.properties.contains(.indicate) else {
            disconnect(); status = "GAIA characteristics have incompatible properties"; return
        }
        command = c; response = r
        data = service.characteristics?.first(where: { $0.uuid == CBUUID(string: MidlandGAIA.dataUUID) })
        pending.insert(r.uuid)
        if let d = data, d.properties.contains(.notify) || d.properties.contains(.indicate) {
            pending.insert(d.uuid)
        }
        status = "Subscribing to GAIA notifications"
        peripheral.setNotifyValue(true, for: r)
        if let d = data, pending.contains(d.uuid) { peripheral.setNotifyValue(true, for: d) }
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, pending.contains(characteristic.uuid) else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect(); status = "Notification subscription failed"; return
        }
        pending.remove(characteristic.uuid)
        guard pending.isEmpty, let c = command, !subscriptionStarted else { return }
        subscriptionStarted = true
        timeout?.cancel()
        let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(MidlandGAIA.subscribe, for: c, type: type)
        connected = true
        status = "Registration sent — hold and release digital PTT"
    }
    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic === command, error != nil else { return }
        disconnect(); status = "GAIA registration write failed"
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, connected, error == nil,
              characteristic === response || characteristic === data, let value = characteristic.value else { return }
        lastPacket = value.map { String(format: "%02X", $0) }.joined(separator: " ")
        guard let edge = MidlandGAIA.edge(value, reversed: reversed) else { return }
        switch edge {
        case .down:
            guard !pressed else { return }
            pressed = true
            status = "PTT down (diagnostic)"
            onEdge?(.down)
            let task = DispatchWorkItem { [weak self] in
                self?.invalidate()
                self?.verified = false
                self?.status = "PTT timeout — retest"
            }
            holdTimeout = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: task)
        case .up:
            guard pressed else { return }
            holdTimeout?.cancel(); holdTimeout = nil
            pressed = false
            verified = true
            status = "PTT down/up detected"
            onEdge?(.up)
        }
    }
}
#endif
