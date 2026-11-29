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
    @Published public var volume: Float = 0.7 { didSet { player.volume = volume } }
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    private var decoder: RadioDecoder?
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
            guard let self=self,self.enabled else { return }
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
    }
    /// Playback-only route, including system-selected Bluetooth A2DP. HFP mic selection is a later phase.
    public func start() {
        guard !enabled else { return }
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default,options:[])
            try session.setActive(true)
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
        let wasRunning=enabled || engine.isRunning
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
