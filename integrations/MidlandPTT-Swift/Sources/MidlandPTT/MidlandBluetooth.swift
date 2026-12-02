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
    @Published public private(set) var observation = MidlandPTTObservation()
    @Published public private(set) var lastPacket = "—"
    @Published public private(set) var characteristicReport:[String] = []
    @Published public var reversed = false {
        didSet { invalidate(); observation = MidlandPTTObservation(); verified = false }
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
    private var pollChannels:[CBCharacteristic]=[]
    private var pollTimer:Timer?
    private var pollInFlight:CBCharacteristic?
    private var pollStarted=0.0
    private var pollIndex=0
    private var lastRead:[CBUUID:Data]=[:]
    @Published public private(set) var pollPairDetected=false
    @Published public private(set) var readCount=0
    @Published public private(set) var registrationStatus:UInt8?
    private var descriptorPending=Set<CBUUID>()
    private var setupTimer:DispatchWorkItem?
    private var compatibilityAttempt=false
    // This branch is a controlled timing experiment, not live accessory PTT.
    private var diagnosticStart=0.0
    private var consecutiveReadFailures=0
    private func trace(_ message:String) {
        let elapsed=ProcessInfo.processInfo.systemUptime-diagnosticStart
        characteristicReport.append(String(format:"+%.3fs ",elapsed)+message)
        if characteristicReport.count>120 {characteristicReport.remove(at:8)}
    }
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
        observation = MidlandPTTObservation()
        diagnosticStart=ProcessInfo.processInfo.systemUptime
        consecutiveReadFailures=0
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
        pressed = false // experiment never emits a radio PTT edge
        onInvalidated?()
    }
    private func reset() {
        if observation.disconnect() { trace("Disconnect cleared held PTT; no release packet counted") }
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
        notificationChannels=[]
        setupTimer?.cancel();setupTimer=nil;descriptorPending=[];compatibilityAttempt=false
        pollTimer?.invalidate();pollTimer=nil;pollInFlight=nil;pollChannels=[];pollIndex=0;lastRead=[:];pollPairDetected=false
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

            // CBTalk requires all four characteristic references, then sends
            // registration without waiting for subscription/descriptor callbacks.
            // We still finish all-service discovery first; this is an A/B timing probe.
            let batteryID=CBUUID(string:"2A19")
            let battery=(peripheral.services ?? []).first(where:{$0.uuid==CBUUID(string:"180F")})?.characteristics?.first(where:{$0.uuid==batteryID})
            guard let r=response, let d=data, let battery=battery, c.properties.contains(.write) else {
                disconnect();status="Early diagnostic requires command/response/data/battery and write-with-response";return
            }
            compatibilityAttempt=true
            if !notificationChannels.contains(where:{$0 === r}) {notificationChannels.append(r)}
            trace("EARLY registration experiment — accessory TX disabled")
            if notifiable(battery) {peripheral.setNotifyValue(true,for:battery)}
            for ch in [c,r,d,battery] {
                if notificationChannels.contains(where:{$0 === ch}) {
                    trace("NOTIFY REQUEST "+ch.uuid.uuidString)
                    peripheral.setNotifyValue(true,for:ch)
                }
                descriptorPending.insert(ch.uuid)
                peripheral.discoverDescriptors(for:ch)
            }
            subscriptionStarted=true
            sendRegistration(peripheral)
            return
        }
        disconnect()
        status="No compatible GAIA write/event path — see characteristic report"
    }
    public func peripheral(_ peripheral:CBPeripheral,didDiscoverDescriptorsFor characteristic:CBCharacteristic,error:Error?) {
        guard self.peripheral === peripheral,descriptorPending.remove(characteristic.uuid) != nil else{return}
        let list=(characteristic.descriptors ?? []).map{$0.uuid.uuidString}.joined(separator:", ")
        trace("DESCRIPTORS \(characteristic.uuid.uuidString): "+(error?.localizedDescription ?? (list.isEmpty ? "(none)" : list)))
        // One outstanding explicit read; only read advertised readable GAIA chars.
        // Busy reads are covered by the periodic diagnostic fallback.
        if registrationSent, error == nil, pollChannels.contains(where:{$0 === characteristic}),
           !characteristic.isNotifying, pollInFlight == nil {
            pollInFlight=characteristic;pollStarted=ProcessInfo.processInfo.systemUptime
            trace("DESCRIPTOR-TRIGGERED READ "+characteristic.uuid.uuidString)
            peripheral.readValue(for:characteristic)
        }
    }
    public func peripheral(_ peripheral:CBPeripheral,didUpdateNotificationStateFor characteristic:CBCharacteristic,error:Error?) {
        guard self.peripheral === peripheral else{return}
        trace("NOTIFY RESULT "+characteristic.uuid.uuidString+" "+(error?.localizedDescription ?? (characteristic.isNotifying ? "enabled" : "disabled")))
        if error != nil || !characteristic.isNotifying {
            notificationChannels.removeAll{$0 === characteristic}
        }
        // Never treat notification setup as authorization; continue observation.
    }
    private func sendRegistration(_ peripheral:CBPeripheral) {
        guard self.peripheral === peripheral,!registrationSent,let c=command else{return}
        let type:CBCharacteristicWriteType=c.properties.contains(.write) ? .withResponse : .withoutResponse
        if type == .withoutResponse && !peripheral.canSendWriteWithoutResponse {
            status="Waiting for GAIA write capacity";return
        }
        registrationSent=true
        trace("WRITE 00 0A 40 01 0B")
        peripheral.writeValue(MidlandGAIA.subscribe,for:c,type:type)
        if type == .withoutResponse { finishRegistration() }
    }
    public func peripheralIsReady(toSendWriteWithoutResponse peripheral:CBPeripheral) {
        if subscriptionStarted {sendRegistration(peripheral)}
    }
    private func finishRegistration(){
        timeout?.cancel();connected=true
        trace("ATT write completed")
        if registrationStatus == nil {status="Early registration sent — diagnostic only"}
        pollTimer?.invalidate()
        pollTimer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){[weak self] _ in self?.pollTick()}
        pollTick()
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
            if now-pollStarted>2 {trace("Read timeout");disconnect();status="GAIA read timed out — report retained"}
            return
        }
        let readable=pollChannels.filter{!$0.isNotifying}
        guard !readable.isEmpty else{return}
        let c=readable[pollIndex % readable.count];pollIndex=(pollIndex+1)%readable.count
        pollInFlight=c;pollStarted=now;peripheral.readValue(for:c)
    }
    private func handlePoll(_ c:CBCharacteristic,_ error:Error?){
        pollInFlight=nil
        if let error=error {
            consecutiveReadFailures+=1
            trace("Read failed "+c.uuid.uuidString+": "+error.localizedDescription)
            if consecutiveReadFailures >= 3 {disconnect();status="Repeated GAIA read failures — report retained"}
            return
        }
        consecutiveReadFailures=0
        guard let value=c.value else{return}
        readCount+=1
        let old=lastRead[c.uuid];lastRead[c.uuid]=value
        guard old != value else{return}
        let hex=value.map{String(format:"%02X",$0)}.joined(separator:" ")
        if !hex.isEmpty {lastPacket=hex}
        trace("READ \(c.uuid.uuidString): \(hex.isEmpty ? "(empty)" : String(hex.prefix(256)))")
        if c === response, let ack=MidlandGAIA.registrationAcknowledgement(value) {observeAck(ack, via: "read");return}
        // The first read establishes a baseline since its value can be cached.
        guard old != nil else{return}
        observeEdge(value, characteristic: c, via: "read")
    }
    private func observeAck(_ ack:UInt8, via:String){
        guard registrationSent else{return}
        trace(String(format:"GAIA registration ACK status 0x%02X",ack)+" via "+via)
        // Preserve a terminal failure, while allowing a status 07 to be followed by a final reply.
        if registrationStatus == nil || registrationStatus == 7 || (registrationStatus == 0 && ack != 7) {
            registrationStatus=ack
        }
        if registrationStatus == 7 { status="GAIA status 0x07 — awaiting a final reply"; return }
        if let rejection=registrationStatus, rejection != 0 {
            invalidate();observation = MidlandPTTObservation();verified=false
            status=String(format:"GAIA registration rejected (0x%02X) — diagnostic only",rejection)
        } else {status="GAIA success response observed via \(via) — test the lower PTT"}
    }
    private func observeEdge(_ value:Data, characteristic:CBCharacteristic, via:String) {
        guard connected, registrationStatus == 0, let edge=MidlandGAIA.edge(value,reversed:reversed) else{return}
        guard observation.record(edge, source: via+":"+characteristic.uuid.uuidString) else{return}
        pressed = observation.heldSource != nil
        if !pressed && via == "read" { pollPairDetected = true }
        trace("PTT \(edge == .down ? "down" : "up") via \(via)")
        status = "PTT \(edge == .down ? "down" : "up") via \(via) (local test)"
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else{return}
        if pollInFlight === characteristic {
            handlePoll(characteristic,error);return
        }
        guard error == nil, let value=characteristic.value else{return}
        guard characteristic === response || characteristic === data || characteristic === command else{return}
        let hex=value.map{String(format:"%02X",$0)}.joined(separator:" ")
        if !hex.isEmpty {lastPacket=hex}
        trace("VALUE "+characteristic.uuid.uuidString+" "+String(hex.prefix(256)))
        if characteristic === response, let ack=MidlandGAIA.registrationAcknowledgement(value) {
            observeAck(ack, via: "notification")
        } else if characteristic.isNotifying {
            observeEdge(value, characteristic: characteristic, via: "notification")
        }
    }
}
#endif
