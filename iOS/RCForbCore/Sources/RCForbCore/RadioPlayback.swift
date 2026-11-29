#if os(iOS)
import Foundation
import AVFoundation
import Combine

/// Main-queue receive playback. No input tap or RF TX.
public final class RadioPlayback: ObservableObject {
    @Published public private(set) var status = "Audio off"
    @Published public private(set) var route = "—"
    @Published public private(set) var enabled = false
    @Published public private(set) var decoded = 0
    @Published public private(set) var dropped = 0
    @Published public var volume: Float = 0.7 { didSet { if !txOn { player.volume = volume } } }
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    private var decoder: RadioDecoder?
    @Published public private(set) var hfpDevices: [String:String] = [:]
    @Published public private(set) var selectedHFP: String?
    @Published public private(set) var micReady = false
    @Published public private(set) var micStatus = "Microphone not configured"
    public var onMicLost: (() -> Void)?
    public var onEncoded: ((Data, Double) -> Void)?
    private var sessionActive = false
    private var hfpMode = false
    private var capture: CapturePipe?
    private var captureGeneration = 0
    private var captureTime = 0.0
    private var encoder: RadioEncoder?
    private var txSamples: [Int16] = []
    private var txOn = false
    private var speexFrames = 0
    private var fraction = 0.0
    private var previousSample: Float?
    private var txStart = 0.0
    public var canTransmit: Bool { micReady && routeMatches() && ProcessInfo.processInfo.systemUptime-captureTime < 1 && (encoder?.codec != .speex || speexFrames > 0) }
    public func setTransmit(_ on: Bool) {
        txOn = on; txSamples = []; fraction = 0; previousSample = nil
        txStart = ProcessInfo.processInfo.systemUptime
        player.volume = on ? 0.05 : volume
    }
    private func routeMatches() -> Bool {
        let r = AVAudioSession.sharedInstance().currentRoute
        guard hfpMode, let id = selectedHFP, let i = r.inputs.first(where: { $0.uid == id && $0.portType == .bluetoothHFP }),
              r.outputs.count == 1, let o = r.outputs.first, o.portType == .bluetoothHFP else { return false }
        return i.portName == o.portName
    }
    public func configureHFP() {
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
            try session.setActive(true); sessionActive = true; hfpMode = true
            hfpDevices = Dictionary((session.availableInputs ?? []).filter { $0.portType == .bluetoothHFP }.map { ($0.uid,$0.portName) }, uniquingKeysWith: { a,_ in a })
            micStatus = "Choose the Midland hands-free input"
            updateRoute()
        } catch { stop(); micStatus = error.localizedDescription }
    }
    public func selectHFP(_ id: String) {
        guard hfpMode, capture == nil, let input = AVAudioSession.sharedInstance().availableInputs?.first(where: { $0.uid == id && $0.portType == .bluetoothHFP }) else { return }
        do {
            try AVAudioSession.sharedInstance().setPreferredInput(input)
            selectedHFP = id; micStatus = "Speak during microphone check"; updateRoute()
        } catch { micStatus = error.localizedDescription }
    }
    public func prepareMic(_ codec: RadioCodec) {
        guard hfpMode, routeMatches(), capture == nil else { micStatus = "Select and confirm HFP route first"; return }
        captureGeneration += 1; let token = captureGeneration
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self = self, token == self.captureGeneration else { return }
                guard allowed, self.routeMatches() else { self.micStatus = "Microphone permission or route unavailable"; return }
                self.beginCapture(codec)
            }
        }
    }
    private func beginCapture(_ codec: RadioCodec) {
        do {
            let input = engine.inputNode
            let fmt = input.outputFormat(forBus: 0)
            guard fmt.sampleRate > 0, fmt.channelCount > 0, fmt.commonFormat == .pcmFormatFloat32 else { micStatus = "Invalid microphone format"; return }
            encoder = try RadioEncoder(codec)
            let pipe = CapturePipe(); capture = pipe
            input.installTap(onBus: 0, bufferSize: 512, format: fmt) { [weak self, weak pipe] buffer,_ in
                pipe?.offer(buffer,rate:fmt.sampleRate) { [weak self] samples,rate,time in self?.consume(samples,rate:rate,time:time) }
            }
            if !engine.isRunning { engine.prepare(); try engine.start() }
            player.volume = volume; if !player.isPlaying { player.play() }; enabled = true
            micStatus = "Speak to verify live microphone; no transmission yet"
        } catch { stop(); micStatus = "Mic setup failed: " + error.localizedDescription }
    }
    private func consume(_ input: [Float], rate: Double, time: Double) {
        guard capture != nil, routeMatches() else { stop(); micStatus = "Microphone route lost"; return }
        captureTime = time
        if !micReady && input.contains(where: { abs($0) > 0.005 }) { micReady = true; micStatus = "Live microphone signal verified" }
        guard txOn, time >= txStart, let encoder = encoder else { return }
        let target: Double = encoder.codec == .opus ? 48000 : 8000
        let stride = rate/target
        guard stride.isFinite, stride > 0 else { stop(); return }
        var data = input
        if let previous = previousSample { data.insert(previous,at:0) }
        previousSample = data.last
        while fraction + 1 < Double(data.count) {
            let i = Int(fraction), f = Float(fraction-Double(i))
            let value = data[i]+(data[i+1]-data[i])*f
            txSamples.append(Int16(clamping:Int(max(-1,min(1,value))*32767)))
            fraction += stride
        }
        fraction -= Double(max(0,data.count-1))
        fraction = max(0,fraction)
        let frame = encoder.codec == .opus ? 960 : speexFrames*160
        guard frame > 0 else { return }
        while txSamples.count >= frame {
            do { let bytes = try encoder.encode(Array(txSamples.prefix(frame))); txSamples.removeFirst(frame); onEncoded?(bytes,time) }
            catch { stop(); micStatus = "Encoder failure"; return }
        }
    }
    private var pendingFrames = 0
    private var epoch = 0
    private var observers: [NSObjectProtocol] = []
    public init() {
        engine.attach(player)
        engine.connect(player,to:engine.mainMixerNode,format:format)
        let center=NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,object:nil,queue:.main) { [weak self] _ in
            self?.updateRoute()
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,object:nil,queue:.main) { [weak self] _ in
            guard let self=self,self.enabled || self.hfpMode else { return }
            self.stop(); self.status="Audio interrupted — enable again"
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange,object:engine,queue:.main) { [weak self] _ in
            guard let self=self,self.enabled else { return }
            self.stop(); self.status="Audio configuration changed — enable again"
        })
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    private func updateRoute() {
        route=AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator:", ")
        if route.isEmpty { route="No output" }
        if hfpMode && capture != nil && !routeMatches() { stop(); micStatus = "Hands-free route lost" }
    }
    /// Playback-only route, including system-selected Bluetooth A2DP. HFP mic selection is a later phase.
    public func start() {
        guard !enabled, !hfpMode else { return }
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default,options:[])
            try session.setActive(true); sessionActive = true
            engine.prepare()
            try engine.start()
            player.volume=volume
            player.play()
            enabled=true; status="Waiting for audio"; decoded=0; dropped=0
            updateRoute()
        } catch {
            stop()
            status="Audio start failed: "+error.localizedDescription
        }
    }
    public func stop() {
        let wasRunning=sessionActive || enabled || engine.isRunning
        let hadMic = capture != nil || hfpMode
        captureGeneration += 1
        if let pipe = capture { pipe.stop(); engine.inputNode.removeTap(onBus: 0) }
        capture=nil; micReady=false; txOn=false; txSamples=[]; encoder=nil; selectedHFP=nil; hfpDevices=[:]; hfpMode=false; sessionActive=false; speexFrames=0
        micStatus="Microphone not configured"
        if hadMic { onMicLost?() }
        enabled=false; epoch+=1
        player.stop(); engine.stop(); decoder=nil; pendingFrames=0
        if wasRunning { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) }
        status="Audio off"; updateRoute()
    }
    public func receive(_ packet: Data, codec name: String) {
        guard enabled, let codec=RadioCodec(rawValue:name) else { return }
        do {
            if decoder?.codec != codec {
                epoch+=1; player.stop(); player.play(); pendingFrames=0
                decoder=try RadioDecoder(codec)
            }
            guard let pcm=try decoder?.decode(packet), !pcm.isEmpty else { return }
            if codec == .speex && speexFrames == 0 { speexFrames = min(10,max(1,pcm.count/960)) }
            if txOn { return }
            // Drop newest above 240ms rather than allow unbounded queued latency.
            if pendingFrames+pcm.count > 11520 { dropped+=1; return }
            guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(pcm.count)),
                  let channel=buffer.floatChannelData?[0] else { return }
            buffer.frameLength=AVAudioFrameCount(pcm.count)
            for i in pcm.indices { channel[i]=Float(pcm[i])/32768 }
            pendingFrames+=pcm.count; decoded+=1
            if decoded==1 { status="Receiving "+name }
            let count=pcm.count, token=epoch
            player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self=self,self.epoch==token else { return }
                    self.pendingFrames=max(0,self.pendingFrames-count)
                }
            }
        } catch {
            dropped+=1
            if decoded==0 { status="Waiting for valid "+name+" packets" }
        }
    }
}
#endif
