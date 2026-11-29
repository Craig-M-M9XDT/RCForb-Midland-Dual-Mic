import Foundation
import Network
import Combine

/// Foreground radio transport. All mutable state and callbacks run on the main queue.
/// Explicit radio controls and locally owned, server-granted PTT; no arbitrary command entry.
public final class RadioSession: ObservableObject {
    @Published public private(set) var status = "Disconnected"
    @Published public private(set) var active = false
    @Published public private(set) var stationName = ""
    @Published public private(set) var receivedCommands = 0
    @Published public private(set) var audioPackets = 0
    @Published public private(set) var frequency = ""
    @Published public private(set) var radioState = RadioSnapshot()
    public func tune(_ hz: Int, vfoB: Bool = false) {
        guard active, loginSent, txOwner == nil, let cmd = radioState.frequencyCommand(hz, vfoB: vfoB) else { return }
        sendCommand(cmd)
    }
    public func selectDropdown(_ name: String, value: String) {
        guard active, loginSent, txOwner == nil, let cmd = radioState.dropdownCommand(name, value: value) else { return }
        sendCommand(cmd)
    }
    @Published public private(set) var chatLines:[String] = []
    public func sendChat(_ text:String) {
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard active,loginSent,!value.isEmpty,value.utf8.count<=512,!value.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}),!value.contains("::") else{return}
        sendCommand("post::chat::"+value)
    }
    public func toggleButton(_ name:String) {
        guard active,loginSent,txOwner==nil,let cmd=radioState.buttonCommand(name) else{return}
        sendCommand(cmd)
    }
    public func adjust(_ name:String,value:Double) {
        guard active,loginSent,txOwner==nil,let cmd=radioState.sliderCommand(name,value:value) else{return}
        sendCommand(cmd)
    }
    @Published public private(set) var serverStateReceived = false
    @Published public private(set) var transport = ""
    @Published public private(set) var txArmed = false
    @Published public private(set) var txOwner: PTTGate.Owner?
    @Published public private(set) var txGranted = false
    @Published public private(set) var txStatus = "TX disarmed"
    public var onTXChanged: ((Bool) -> Void)?
    public var audioEligible: (() -> Bool)?
    private var gate = PTTGate()
    private var latchedButton: String?
    private var pendingAudio = 0
    private var grantTime = 0.0
    private var releasePending = false
    public var codec: RadioCodec { mode == "V10 UDP" ? .opus : .speex }
    private var txButton: String? {
        if radioState.buttons["TX"] != nil { return "TX" }
        if radioState.buttons["TXd"] != nil { return "TXd" }
        return nil
    }
    public var canArmTX: Bool {
        active && loginSent && radioState.ready && radioState.access == .open && radioState.txPermission &&
        !radioState.pttGranted && (radioState.buttons["TX"] ?? 0) == 0 && (radioState.buttons["TXd"] ?? 0) == 0 &&
        (mode == "V10 UDP" || (audioReady && txButton != nil)) && !releasePending
    }
    public func armTX() {
        guard canArmTX else { txStatus = "TX blocked: station access / TX permission / state not confirmed"; return }
        guard audioEligible?() == true else { txStatus = "TX blocked: microphone route or signal not ready"; return }
        txArmed = true; txStatus = "Armed — hold PTT"
    }
    public func disarmTX(_ reason: String = "TX disarmed") {
        txArmed = false
        releasePTT()
        txStatus = reason
    }
    @discardableResult public func pressPTT(_ owner: PTTGate.Owner) -> Bool {
        guard gate.press(owner, eligible: txArmed && canArmTX && audioEligible?() == true, now: now) else {
            if gate.owner == nil { txStatus = !txArmed ? "PTT blocked: arm TX in settings" : audioEligible?() != true ? "PTT blocked: microphone not ready" : "PTT blocked: station access or cooldown" };return false
        }
        latchedButton = txButton; txOwner = owner; txGranted = false
        txStatus = "Waiting for server PTT grant"
        // Queue both request edges in order on the command socket. V7 marker uses audio socket.
        if let button = latchedButton { sendCommand("radio::button::" + button + "::1") }
        if mode == "V10 UDP", let c = command { send(Data([3]), on: c) }
        else if let a = audio { send(RadioWire.pttMarker, on: a) }
        return true
    }
    public func releasePTT(_ owner: PTTGate.Owner? = nil) {
        guard gate.release(owner, now: now) else { return }
        txOwner = nil; txGranted = false; onTXChanged?(false)
        if let button = latchedButton { sendCommand("radio::button::" + button + "::0") }
        latchedButton = nil
        if mode == "V10 UDP", let c = command { send(Data([6]), on: c) }
        txStatus = txArmed ? "Armed — released" : "TX disarmed"
    }
    public func sendTXAudio(_ bytes: Data, capturedAt: Double) {
        guard gate.owner != nil, gate.granted, txArmed, capturedAt >= grantTime,
              now-capturedAt < 0.25, !bytes.isEmpty, bytes.count <= 4096 else { return }
        guard !gate.expired(now: now) else { disarmTX("PTT timeout — rearm required"); return }
        guard audioEligible?() == true else { disarmTX("Audio route lost"); return }
        guard pendingAudio < 4 else { disarmTX("TX audio queue stalled"); return }
        guard let socket = mode == "V10 UDP" ? command : audio else { disarmTX("TX socket lost"); return }
        pendingAudio += 1
        send(mode == "V10 UDP" ? bytes : RadioWire.tcpAudio(bytes), on: socket) { [weak self] in
            if let self = self { self.pendingAudio = max(0,self.pendingAudio-1) }
        }
    }
    public var onRXAudio: ((Data, String) -> Void)?
    public var onEnded: (() -> Void)?
    private var command: NWConnection?
    private var audio: NWConnection?
    private var mode = ""
    private var timer: Timer?
    private var epoch = 0
    private var target: RemoteStation?
    private var user = ""
    private var hash = ""
    private var commandReady = false
    private var audioReady = false
    private var flowing = false
    private var loginSent = false
    private var started = 0.0
    private var lastData = 0.0
    private var lastHeartbeat = 0.0
    private var lastPing = 0.0
    private var resentSession = false
    private var commandParser = TCPCommandParser()
    private var audioParser = TCPAudioParser()
    public init() {}
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    public func connect(station: RemoteStation, user: String, passwordMD5: String) {
        disconnect()
        guard (1...65535).contains(station.port), (1...65535).contains(station.voipPort),
              !station.host.isEmpty, !user.isEmpty,
              user.utf8.allSatisfy({ $0 > 32 && $0 < 127 && $0 != 44 }),
              passwordMD5.count == 32, passwordMD5.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            status = "Invalid station endpoint or login format"; return
        }
        self.target = station; self.user = user; hash = passwordMD5
        stationName = station.name
        active = true
        chatLines=[]; receivedCommands = 0; audioPackets = 0; frequency = ""; serverStateReceived = false
        start("V10 UDP")
    }
    private func start(_ kind: String) {
        guard let station = target,
              let port = NWEndpoint.Port(rawValue: UInt16(station.port)),
              let audioPort = NWEndpoint.Port(rawValue: UInt16(station.voipPort)) else { finish("Invalid endpoint"); return }
        clearSockets()
        mode = kind; transport = kind; status = "Connecting — " + kind
        started = now; lastData = now; lastHeartbeat = 0; lastPing = 0
        flowing = false; loginSent = false; commandReady = false; audioReady = false
        radioState = RadioSnapshot(); serverStateReceived = false; frequency = ""
        resentSession = false; commandParser = TCPCommandParser(); audioParser = TCPAudioParser()
        let token = epoch
        let host = NWEndpoint.Host(station.host)
        let udp = kind == "V10 UDP"
        let tcpOptions=NWProtocolTCP.Options();tcpOptions.noDelay=true
        let c = NWConnection(host: host, port: port, using: udp ? .udp : NWParameters(tls:nil,tcp:tcpOptions))
        command = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self = self, let c = c, self.epoch == token else { return }
            switch state {
            case .ready:
                self.commandReady = true
                if udp {
                    for _ in 0..<3 { self.send(Data([253]), on: c) }
                    self.receiveUDP(c, token: token)
                } else { self.receiveTCP(c, isAudio: false, token: token) }
                self.tick()
            case .failed: self.failed("Command connection failed")
            default: break
            }
        }
        c.start(queue: .main)
        if !udp {
            let options=NWProtocolTCP.Options();options.noDelay=true
            let a = NWConnection(host: host, port: audioPort, using: NWParameters(tls:nil,tcp:options))
            audio = a
            a.stateUpdateHandler = { [weak self, weak a] state in
                guard let self = self, let a = a, self.epoch == token else { return }
                switch state {
                case .ready:
                    self.audioReady = true
                    self.receiveTCP(a, isAudio: true, token: token)
                    self.tick()
                case .failed: self.failed("Audio socket failed")
                default: break
                }
            }
            a.start(queue: .main)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func send(_ bytes: Data, on connection: NWConnection, then: (() -> Void)? = nil) {
        let token = epoch
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            guard let self = self, self.epoch == token else { return }
            if error != nil { self.failed("Socket write failed") } else { then?() }
        })
    }
    private func sendCommand(_ text: String, then: (() -> Void)? = nil) {
        guard let c = command else { return }
        send(mode == "V10 UDP" ? RadioWire.udpCommand(text) : RadioWire.tcpCommand(text), on: c, then: then)
    }
    private func login() {
        guard !loginSent, flowing, commandReady, mode == "V10 UDP" || audioReady else { return }
        if mode == "V7 TCP" && RadioWire.sessionLogin(user: user, hash: hash) == nil {
            finish("Username too long for V7 session"); return
        }
        loginSent = true
        status = "Transport responding — requesting radio state"
        sendCommand("get id") { [weak self] in
            guard let self = self else { return }
            self.sendCommand("login " + self.user + " " + self.hash) { [weak self] in
                guard let self = self else { return }
                if let a = self.audio, let bytes = RadioWire.sessionLogin(user: self.user, hash: self.hash) {
                    self.send(bytes, on: a) { [weak self] in self?.requestState() }
                } else { self.requestState() }
            }
        }
    }
    private func requestState() {
        sendCommand("set protocol rcs") { [weak self] in self?.sendCommand("radio::request-state") }
    }
    private func tick() {
        guard active else { return }
        let time = now
        if gate.expired(now: time) { disarmTX("PTT timeout — rearm required") }
        if txArmed && audioEligible?() != true { disarmTX("Audio unavailable — rearm required") }
        if !loginSent && time - started > (mode == "V10 UDP" ? 3 : 8) {
            failed("No station response"); return
        }
        if time - lastData > 15 { failed("Station timeout"); return }
        if commandReady && time - lastHeartbeat >= 4 {
            lastHeartbeat = time
            if mode == "V10 UDP", let c = command { send(Data([0]), on: c) }
            else if audioReady {
                sendCommand("post::heartbeat::" + String(Int64(Date().timeIntervalSince1970 * 1000)))
                sendCommand("post::check::cantune")
            }
        }
        if time - lastPing >= (mode == "V10 UDP" ? 1 : 2) {
            lastPing = time
            if mode == "V10 UDP", commandReady, let c = command { send(Data([5]), on: c) }
            else if audioReady, let a = audio { send(RadioWire.ima, on: a) }
        }
        login()
    }
    private func receiveUDP(_ c: NWConnection, token: Int) {
        c.receiveMessage { [weak self, weak c] data, _, _, error in
            guard let self = self, let c = c, self.epoch == token else { return }
            if error != nil { self.failed("UDP receive failed"); return }
            if let data = data, let packet = RadioWire.udpPacket(data) {
                self.lastData = self.now; self.flowing = true; self.handle(packet)
                if self.epoch == token { self.login() }
            }
            if self.epoch == token { self.receiveUDP(c, token: token) }
        }
    }
    private func receiveTCP(_ c: NWConnection, isAudio: Bool, token: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak c] data, _, complete, error in
            guard let self = self, let c = c, self.epoch == token else { return }
            if error != nil || complete { self.failed("TCP socket closed"); return }
            if let data = data, !data.isEmpty {
                do {
                    let packets = try isAudio ? self.audioParser.append(data) : self.commandParser.append(data)
                    if !isAudio { self.lastData = self.now; self.flowing = true }
                    for packet in packets {
                        guard self.epoch == token else { return }
                        self.handle(packet)
                    }
                    if self.epoch == token { self.login() }
                } catch { self.failed("Malformed TCP data"); return }
            }
            if self.epoch == token { self.receiveTCP(c, isAudio: isAudio, token: token) }
        }
    }
    private func handle(_ packet: RadioPacket) {
        switch packet {
        case .command(let raw):
            receivedCommands += 1
            if raw.hasPrefix("chat::") { let line=String(raw.dropFirst(6)); chatLines.append(String((line.removingPercentEncoding ?? line).prefix(1024))); if chatLines.count>100 { chatLines.removeFirst(chatLines.count-100) } }
            let text = raw.replacingOccurrences(of: "post::", with: "radio::")
            if text.hasPrefix("radio::frequency::") {
                frequency = String(text.dropFirst("radio::frequency::".count).prefix(32))
            }
            var next = radioState
            next.apply(raw)
            if next != radioState { radioState = next }
            if txArmed && (!radioState.txPermission || radioState.access == .closed) { disarmTX("Station TX permission lost") }
            if radioState.ready && !serverStateReceived {
                serverStateReceived = true
                status = "Radio state received — RX and tuning preview"
            }
        case .audio(let data):
            audioPackets += 1
            onRXAudio?(data, mode == "V10 UDP" ? "Opus" : "Speex")
        case .control(let value):
            var next = radioState; next.applyControl(value)
            if next != radioState { radioState = next }
            if value == 3, gate.owner != nil, !gate.granted, txArmed {
                guard audioEligible?() == true else { disarmTX("Audio unavailable"); return }
                let time = now
                guard gate.grant(now: time) else { disarmTX("PTT timeout — rearm required"); return }
                txGranted = true; grantTime = time
                txStatus = "Server granted PTT"; onTXChanged?(true)
            } else if value == 6, gate.owner != nil {
                disarmTX("Server revoked PTT")
            }
            if value == 254 { finish("Station disconnected") }
        case .session(let sid):
            if loginSent, !resentSession, sid != user.lowercased() + "," + hash,
               let a = audio, let bytes = RadioWire.sessionLogin(user: user, hash: hash) {
                resentSession = true
                send(bytes, on: a)
            }
        }
    }
    private func failed(_ reason: String) {
        if mode == "V10 UDP" && !loginSent { start("V7 TCP") }
        else { finish(reason) }
    }
    private func clearSockets() {
        epoch += 1
        timer?.invalidate(); timer = nil
        command?.stateUpdateHandler = nil; audio?.stateUpdateHandler = nil
        command?.cancel(); audio?.cancel(); command = nil; audio = nil
    }
    private func finish(_ reason: String) {
        disarmTX()
        clearSockets()
        pendingAudio = 0; releasePending = false
        target = nil; user = ""; hash = ""; active = false; status = reason
        radioState = RadioSnapshot(); serverStateReceived = false; frequency = ""
        onEnded?()
    }
    public func disconnect() {
        // Queue unkey before USEROUT; network loss cannot guarantee remote release.
        disarmTX()
        if let c = command, commandReady {
            c.send(content: Data([254]), completion: .contentProcessed { _ in c.cancel() })
            command = nil
            c.stateUpdateHandler = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { c.cancel() }
        }
        finish("Disconnected")
    }
}
