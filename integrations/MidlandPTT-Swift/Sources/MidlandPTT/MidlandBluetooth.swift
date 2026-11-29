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
    @Published public private(set) var characteristicReport:[String] = []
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
    private var notificationChannels:[CBCharacteristic] = []
    private var registrationSent=false
    private var registration = MidlandGAIA.Registration()
    private var pollChannels:[CBCharacteristic]=[]
    private var pollTimer:Timer?
    private var pollInFlight:CBCharacteristic?
    private var pollStarted=0.0
    private var pollIndex=0
    private var lastRead:[CBUUID:Data]=[:]
    private var pollDown=Set<CBUUID>()
    @Published public private(set) var pollPairDetected=false
    @Published public private(set) var readCount=0
    @Published public private(set) var registrationStatus:UInt8?
    private var descriptorPending=Set<CBUUID>()
    private var setupTimer:DispatchWorkItem?
    private var compatibilityAttempt=false
    private var remainingServices=Set<CBUUID>()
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
        characteristicReport=[]
        status = "Scanning for nearby Bluetooth accessories"
        // Service advertising is not established. Discover all, let user choose.
        central?.scanForPeripherals(withServices: nil, options: nil)
    }
    public func connect(_ id: UUID) {
        guard let target = discovered[id], peripheral == nil, central?.state == .poweredOn else { return }
        central?.stopScan()
        characteristicReport=[];lastPacket="—";readCount=0;pollPairDetected=false;registrationStatus=nil
        peripheral = target
        target.delegate = self
        status = "Connecting to " + (target.name ?? "accessory")
        let task = DispatchWorkItem { [weak self] in
            guard let self = self, !self.connected else { return }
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
        if pressed { pressed = false; if !notificationChannels.isEmpty { onEdge?(.up) } }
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
        registrationSent=false
        registration = MidlandGAIA.Registration()
        registrationStatus = nil
        notificationChannels=[]
        setupTimer?.cancel();setupTimer=nil;descriptorPending=[];compatibilityAttempt=false
        pollTimer?.invalidate();pollTimer=nil;pollInFlight=nil;pollChannels=[];pollIndex=0;lastRead=[:];pollDown=[];pollPairDetected=false
        remainingServices=[]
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
        let normalized=name.uppercased().filter{$0.isLetter || $0.isNumber}
        guard normalized.contains("DUALMIKE") || normalized.contains("DUALMIC") || normalized.contains("CBTALK") || normalized.contains("MIDLAND") else{return}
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
        remainingServices=Set(services.map{$0.uuid})
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }
    private func notifiable(_ c:CBCharacteristic)->Bool {
        let p=c.properties
        return p.contains(.notify) || p.contains(.indicate) || p.contains(.notifyEncryptionRequired) || p.contains(.indicateEncryptionRequired)
    }
    private func writable(_ c:CBCharacteristic)->Bool {
        c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse)
    }
    private func propertiesText(_ c:CBCharacteristic)->String {
        let p=c.properties
        var names:[String]=[]
        for (flag,name) in [(CBCharacteristicProperties.read,"read"),(.write,"write"),(.writeWithoutResponse,"writeWithoutResponse"),(.notify,"notify"),(.indicate,"indicate"),(.notifyEncryptionRequired,"encryptedNotify"),(.indicateEncryptionRequired,"encryptedIndicate"),(.broadcast,"broadcast")] {
            if p.contains(flag){names.append(name)}
        }
        return String(format:"0x%02lX",p.rawValue)+" "+names.joined(separator:", ")
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else{return}
        remainingServices.remove(service.uuid)
        for c in service.characteristics ?? [] {
            characteristicReport.append(service.uuid.uuidString+" / "+c.uuid.uuidString+" / "+propertiesText(c))
        }
        guard remainingServices.isEmpty,command==nil else{return}
        let commandID=CBUUID(string:MidlandGAIA.commandUUID)
        let responseID=CBUUID(string:MidlandGAIA.responseUUID)
        let dataID=CBUUID(string:MidlandGAIA.dataUUID)
        // Only write to the documented command UUID. A notify-capable data
        // characteristic can carry the event stream even if response is read-only.
        for service in peripheral.services ?? [] {
            let chars=service.characteristics ?? []
            guard let c=chars.first(where:{$0.uuid==commandID && writable($0)}) else{continue}
            let channels=chars.filter{($0.uuid==responseID || $0.uuid==dataID || $0.uuid==commandID) && notifiable($0)}
            let readable=chars.filter{($0.uuid==responseID || $0.uuid==dataID) && $0.properties.contains(.read)}
            guard !channels.isEmpty || !readable.isEmpty else{continue}
            command=c
            response=chars.first(where:{$0.uuid==responseID})
            data=chars.first(where:{$0.uuid==dataID})
            notificationChannels=channels
            pollChannels=readable
            // CBTalk 2.1.8 explicitly requests response notifications and
            // discovers characteristic descriptors. Mirror this in a bounded diagnostic.
            if let r=response, !notificationChannels.contains(where:{$0 === r}) {
                notificationChannels.append(r);compatibilityAttempt=true
            }
            let inspect=chars.filter{$0.uuid==commandID || $0.uuid==responseID || $0.uuid==dataID}
            descriptorPending=Set(inspect.map{$0.uuid})
            status="Discovering GAIA descriptors"
            for ch in inspect {peripheral.discoverDescriptors(for:ch)}
            let task=DispatchWorkItem{[weak self,weak peripheral] in
                guard let self=self,let peripheral=peripheral,self.peripheral === peripheral,!self.descriptorPending.isEmpty else{return}
                self.characteristicReport.append("Descriptor discovery timeout");self.descriptorPending=[];self.beginSubscriptions(peripheral)
            }
            setupTimer=task;DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:task)
            return
        }
        disconnect()
        status="No compatible GAIA write/event path — see characteristic report"
    }
    public func peripheral(_ peripheral:CBPeripheral,didDiscoverDescriptorsFor characteristic:CBCharacteristic,error:Error?) {
        guard self.peripheral === peripheral,descriptorPending.remove(characteristic.uuid) != nil else{return}
        let list=(characteristic.descriptors ?? []).map{$0.uuid.uuidString}.joined(separator:", ")
        characteristicReport.append("DESCRIPTORS \(characteristic.uuid.uuidString): "+(error?.localizedDescription ?? (list.isEmpty ? "(none)" : list)))
        if descriptorPending.isEmpty {setupTimer?.cancel();setupTimer=nil;beginSubscriptions(peripheral)}
    }
    private func beginSubscriptions(_ peripheral:CBPeripheral){
        guard self.peripheral === peripheral,!subscriptionStarted else{return}
        if compatibilityAttempt {characteristicReport.append("CBTalk compatibility probe: requesting response notifications despite advertised flags; diagnostic only")}
        pending=Set(notificationChannels.map{$0.uuid})
        if pending.isEmpty {subscriptionStarted=true;sendRegistration(peripheral);return}
        status="Requesting GAIA notifications"
        for channel in notificationChannels {peripheral.setNotifyValue(true,for:channel)}
        let task=DispatchWorkItem{[weak self,weak peripheral] in
            guard let self=self,let peripheral=peripheral,self.peripheral === peripheral,!self.subscriptionStarted else{return}
            self.characteristicReport.append("Notification request timeout; falling back to available read path")
            self.notificationChannels.removeAll{!$0.isNotifying}
            self.pending=[]
            self.finishSubscriptions(peripheral)
        }
        setupTimer=task;DispatchQueue.main.asyncAfter(deadline:.now()+3,execute:task)
    }
    private func finishSubscriptions(_ peripheral:CBPeripheral){
        guard !subscriptionStarted else{return}
        setupTimer?.cancel();setupTimer=nil
        guard !notificationChannels.isEmpty || !pollChannels.isEmpty else{disconnect();status="No GAIA event path — see report";return}
        subscriptionStarted=true;sendRegistration(peripheral)
    }
    public func peripheral(_ peripheral:CBPeripheral,didUpdateNotificationStateFor characteristic:CBCharacteristic,error:Error?) {
        guard self.peripheral === peripheral,notificationChannels.contains(where:{$0 === characteristic}) else{return}
        if registrationSent {
            if error != nil || !characteristic.isNotifying {disconnect();status="GAIA event subscription lost"}
            return
        }
        guard pending.contains(characteristic.uuid) else{return}
        pending.remove(characteristic.uuid)
        if error != nil || !characteristic.isNotifying {
            characteristicReport.append("Subscribe failed: "+characteristic.uuid.uuidString+" "+(error?.localizedDescription ?? "not notifying"))
            notificationChannels.removeAll{$0 === characteristic}
        }
        guard pending.isEmpty else{return}
        finishSubscriptions(peripheral)
    }
    private func sendRegistration(_ peripheral:CBPeripheral) {
        guard self.peripheral === peripheral,!registrationSent,let c=command else{return}
        let type:CBCharacteristicWriteType=c.properties.contains(.write) ? .withResponse : .withoutResponse
        if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse {
            status="Waiting for GAIA write capacity";return
        }
        registrationSent=true
        characteristicReport.append("WRITE 00 0A 40 01 0B")
        peripheral.writeValue(MidlandGAIA.subscribe,for:c,type:type)
        if type == .withoutResponse { finishRegistration() }
    }
    public func peripheralIsReady(toSendWriteWithoutResponse peripheral:CBPeripheral) {
        if subscriptionStarted {sendRegistration(peripheral)}
    }
    private func finishRegistration(){
        timeout?.cancel();connected=true
        if notificationChannels.isEmpty {
            status="Registration sent — polling read characteristics (diagnostic only)"
            pollTimer?.invalidate()
            pollTimer=Timer.scheduledTimer(withTimeInterval:0.075,repeats:true){[weak self] _ in self?.pollTick()}
            pollTick()
        } else {updateRegistrationStatus()}
    }
    public func peripheral(_ peripheral:CBPeripheral,didWriteValueFor characteristic:CBCharacteristic,error:Error?) {
        guard self.peripheral === peripheral,characteristic === command,registrationSent else{return}
        if let error=error {characteristicReport.append("Write failed: "+error.localizedDescription);disconnect();status="GAIA registration write failed";return}
        finishRegistration()
    }
    private func pollTick(){
        guard connected,let peripheral=peripheral,!pollChannels.isEmpty else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if pollInFlight != nil {
            if now-pollStarted>2 {characteristicReport.append("Read timeout");disconnect();status="GAIA read timed out"}
            return
        }
        let c=pollChannels[pollIndex % pollChannels.count];pollIndex=(pollIndex+1)%pollChannels.count
        pollInFlight=c;pollStarted=now;peripheral.readValue(for:c)
    }
    private func handlePoll(_ c:CBCharacteristic,_ error:Error?){
        pollInFlight=nil
        if let error=error {characteristicReport.append("Read failed "+c.uuid.uuidString+": "+error.localizedDescription);disconnect();status="GAIA read failed — see report";return}
        guard let value=c.value else{return}
        readCount+=1
        let old=lastRead[c.uuid];lastRead[c.uuid]=value
        guard old != value else{return}
        let hex=value.map{String(format:"%02X",$0)}.joined(separator:" ")
        if !hex.isEmpty {lastPacket=hex}
        characteristicReport.append("READ \(c.uuid.uuidString): \(hex.isEmpty ? "(empty)" : String(hex.prefix(256)))")
        if characteristicReport.count>80 {characteristicReport.remove(at:8)}
        if let ack=MidlandGAIA.registrationAcknowledgement(value) {observeAck(ack);return}
        // Initial values may be stale. Only transitions after the first read
        // are evidence, and never send RF PTT from this diagnostic path.
        guard old != nil,let edge=MidlandGAIA.edge(value,reversed:reversed) else{return}
        if edge == .down {
            pollDown.insert(c.uuid);pressed=true;status="Polled PTT down — diagnostic only"
        } else if pollDown.remove(c.uuid) != nil {
            pressed=false;pollPairDetected=true;status="Polled PTT down/up detected — diagnostic only"
        }
    }
    private func observeAck(_ ack: UInt8) {
        guard registration.observe(ack) else { return }
        registrationStatus = ack
        characteristicReport.append(String(format: "GAIA registration ACK status 0x%02X", ack))
        if ack != 0 {
            invalidate()
            verified = false
        }
        updateRegistrationStatus()
    }

    private func updateRegistrationStatus() {
        switch registration.status {
        case 0:
            status = notificationChannels.isEmpty || compatibilityAttempt ?
                "GAIA registration accepted — diagnostic only" : "GAIA registration accepted — test PTT"
        case let ack?:
            status = String(format: "GAIA registration rejected (0x%02X) — diagnostic only", ack)
        case nil:
            status = "Registration sent — awaiting GAIA acknowledgement"
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if self.peripheral === peripheral,connected,notificationChannels.isEmpty,pollInFlight === characteristic {
            handlePoll(characteristic,error);return
        }
        guard self.peripheral === peripheral, registrationSent, error == nil,
              notificationChannels.contains(where: { $0 === characteristic }),
              let value = characteristic.value else { return }
        lastPacket = value.map { String(format: "%02X", $0) }.joined(separator: " ")
        // Notifications may deliver the GAIA ACK before the ATT write callback.
        if let ack = MidlandGAIA.registrationAcknowledgement(value) { observeAck(ack); return }
        guard connected, let edge = MidlandGAIA.edge(value, reversed: reversed) else { return }
        if compatibilityAttempt {characteristicReport.append("Diagnostic notification: "+lastPacket);return}
        guard registration.acceptsEvents else { return }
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
