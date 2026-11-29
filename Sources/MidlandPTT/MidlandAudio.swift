// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Craig M (M9XDT)
// See LICENSE for licence terms and warranty disclaimer.
#if os(iOS)
import Foundation
import AVFoundation
import Combine

/// Main-queue, explicit HFP selection and local record/playback test.
/// Never connects to a radio. The host must exclusively own the audio session
/// during this test, and stop any radio playback or capture beforehand.
public final class MidlandAudio: ObservableObject {
    public struct Device: Identifiable, Equatable {
        public let id: String
        public let name: String
    }
    @Published public private(set) var devices: [Device] = []
    @Published public private(set) var selectedID: String?
    @Published public private(set) var status = "Audio not configured"
    @Published public private(set) var route = "—"
    @Published public private(set) var ready = false
    @Published public private(set) var testing = false
    @Published public private(set) var tested = false
    private let session = AVAudioSession.sharedInstance()
    private var ownsSession = false
    private var generation = 0
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var file: URL?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    public init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: .main) { [weak self] _ in
            guard let self = self, self.ownsSession else { return }
            self.close()
            self.status = "Interrupted — reconfigure audio"
        })
    }
    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        timer?.invalidate()
        recorder?.stop()
        player?.stop()
        if let file = file { try? FileManager.default.removeItem(at: file) }
    }
    public func prepare() {
        close()
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
            ownsSession = true
            try session.setActive(true)
            status = "Select the paired Midland hands-free input"
            refresh()
        } catch {
            close()
            status = "Audio configuration failed: " + error.localizedDescription
        }
    }
    public func select(_ id: String) {
        guard ownsSession, !testing,
              let input = session.availableInputs?.first(where: { $0.uid == id && $0.portType == .bluetoothHFP }) else {
            status = "Selected hands-free input unavailable"; return
        }
        tested = false
        selectedID = id
        do {
            try session.setPreferredInput(input)
            status = "Waiting for hands-free route"
            refresh()
        } catch { selectedID = nil; ready = false; status = error.localizedDescription }
    }
    private func correctRoute() -> Bool {
        guard ownsSession, let id = selectedID,
              let input = session.currentRoute.inputs.first(where: { $0.uid == id && $0.portType == .bluetoothHFP }),
              session.currentRoute.outputs.count == 1,
              let output = session.currentRoute.outputs.first,
              output.portType == .bluetoothHFP else { return false }
        // HFP input/output UIDs may differ. Require matching advertised port names
        // rather than claiming CoreBluetooth and HFP share a hardware identifier.
        return input.portName == output.portName
    }
    public func refresh() {
        guard ownsSession else { return }
        devices = (session.availableInputs ?? []).filter { $0.portType == .bluetoothHFP }
            .map { Device(id: $0.uid, name: $0.portName) }
        let inputs = session.currentRoute.inputs.map { $0.portName }.joined(separator: ", ")
        let outputs = session.currentRoute.outputs.map { $0.portName }.joined(separator: ", ")
        route = "Mic: " + inputs + " / Speaker: " + outputs
        let wasReady = ready
        ready = correctRoute()
        if wasReady && !ready {
            cancelTest()
            status = "Hands-free route lost — select again"
        } else if ready && !wasReady {
            status = "Hands-free route selected — test microphone"
        }
    }
    public func test() {
        guard ready, !testing, correctRoute() else { return }
        tested = false
        testing = true
        generation += 1
        let token = generation
        session.requestRecordPermission { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self = self, self.generation == token, self.testing else { return }
                guard allowed, self.correctRoute() else {
                    self.cancelTest()
                    self.status = "Microphone permission denied or route changed"
                    return
                }
                self.beginRecording(token)
            }
        }
    }
    private func beginRecording(_ token: Int) {
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
            file = url
            let r = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false
            ])
            recorder = r
            r.isMeteringEnabled = true
            guard r.record(forDuration: 2.5) else { throw NSError(domain: "MidlandAudio", code: 1) }
            status = "Speak into the Midland mic for 2 seconds"
            let start = ProcessInfo.processInfo.systemUptime
            var peak: Float = -160
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
                guard let self = self, self.generation == token, self.testing else { t.invalidate(); return }
                guard self.correctRoute() else { self.cancelTest(); self.status = "Audio route lost"; return }
                r.updateMeters()
                peak = max(peak, r.peakPower(forChannel: 0))
                if ProcessInfo.processInfo.systemUptime - start >= 2.0 {
                    t.invalidate()
                    r.stop()
                    self.recorder = nil
                    guard peak > -45 else {
                        self.cancelTest(); self.status = "No clear microphone signal — try again"; return
                    }
                    self.playRecording(token)
                }
            }
        } catch { cancelTest(); status = "Recording failed: " + error.localizedDescription }
    }
    private func playRecording(_ token: Int) {
        do {
            guard correctRoute(), let file = file else { throw NSError(domain: "MidlandAudio", code: 2) }
            let p = try AVAudioPlayer(contentsOf: file)
            player = p
            guard p.duration > 0.5, p.play() else { throw NSError(domain: "MidlandAudio", code: 3) }
            status = "Listen for your voice on the Midland speaker"
            let deadline = ProcessInfo.processInfo.systemUptime + p.duration + 2
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
                guard let self = self, self.generation == token, self.testing else { t.invalidate(); return }
                guard self.correctRoute(), ProcessInfo.processInfo.systemUptime < deadline else {
                    self.cancelTest(); self.status = "Playback failed or route lost"; return
                }
                if !p.isPlaying {
                    self.cancelTest()
                    self.tested = true
                    self.status = "Loopback completed — confirm you heard your voice"
                }
            }
        } catch { cancelTest(); status = "Playback failed: " + error.localizedDescription }
    }
    public func cancelTest() {
        generation += 1
        timer?.invalidate(); timer = nil
        recorder?.stop(); recorder = nil
        player?.stop(); player = nil
        if let file = file { try? FileManager.default.removeItem(at: file) }
        file = nil
        testing = false; tested = false
    }
    public func close() {
        cancelTest()
        let release = ownsSession
        ownsSession = false
        if release {
            try? session.setPreferredInput(nil)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        selectedID = nil; ready = false; devices = []; route = "—"
        status = "Audio not configured"
    }
}
#endif
