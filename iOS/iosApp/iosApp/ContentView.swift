import SwiftUI
import UIKit
import MidlandPTT

enum AppBuildInfo {
    private static let info = Bundle.main.infoDictionary ?? [:]
    static let version = info["CFBundleShortVersionString"] as? String ?? "unknown"
    static let build = info["CFBundleVersion"] as? String ?? "unknown"
    static let commit: String = {
        let value = info["RCForbSourceCommit"] as? String ?? "unknown"
        return value.count > 12 ? String(value.prefix(12)) : value
    }()
    static var summary: String { "Version \(version) (\(build)) · \(commit)" }
}

struct ContentView: View {
    @StateObject private var mic = MidlandBluetooth()
    @StateObject private var audio = MidlandAudio()
    @State private var tab = 0
    @StateObject private var model = RemoteHamsModel()
    @State private var midlandArmed = false
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TabView(selection: $tab) {
            RemoteHamsView(model: model, mic: mic, midlandArmed: $midlandArmed)
                .tabItem { Label("RCForb", systemImage: "radio") }.tag(0)
            NavigationStack {
                List {
                    Section("Midland diagnostics — no RF transmission") {
                        Text(mic.status)
                        Text("Last packet: " + mic.lastPacket).font(.caption.monospaced())
                        Text(mic.verified ? "PTT pair detected" : mic.pollPairDetected ? "Polled PTT pair detected — diagnostic only" : "Press/release test required")
                        Text("GATT reads: \(mic.readCount)").font(.caption)
                        Text("Registration ACK: "+(mic.registrationStatus.map{String(format:"0x%02X",$0)} ?? "Not received")).font(.caption.monospaced())
                        Toggle("Reverse PTT", isOn: $mic.reversed)
                        Button("Scan for microphone") { mic.scan() }
                        Button("Disconnect", role: .destructive) { mic.disconnect() }
                    }
                    Section("GAIA characteristic report") {
                        Text("Copy this report if PTT registration fails.").font(.caption)
                        ForEach(Array(mic.characteristicReport.enumerated()),id: \.offset) { _,line in
                            Text(line).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        Button("Copy Bluetooth report") {
                            UIPasteboard.general.string=mic.status+"\n"+mic.characteristicReport.joined(separator:"\n")+"\nLast packet: "+mic.lastPacket
                        }.disabled(mic.characteristicReport.isEmpty)
                    }
                    Section("Select your Midland device") {
                        ForEach(mic.devices) { device in
                            Button(device.name) { mic.connect(device.id) }
                        }
                    }
                    Section("Hands-free audio — local test only") {
                        Text(audio.status)
                        Text(audio.route).font(.caption)
                        Button("Configure Bluetooth audio") { audio.prepare() }
                        ForEach(audio.devices) { device in
                            Button(device.name + (audio.selectedID == device.id ? " ✓" : "")) { audio.select(device.id) }
                                .disabled(audio.testing)
                        }
                        Button("Record and play back") { audio.test() }
                            .disabled(!audio.ready || audio.testing)
                        Button("Release audio session") { audio.close() }
                        Text("Pair the Midland in iOS Settings first. Select the corresponding hands-free port. No recording is sent to a radio; the temporary file is deleted after playback.").font(.caption)
                    }
                    Section("About") {
                        Text("Experimental GATT diagnostic. Login, lobby and receive-only connection diagnostics are available in the RCForb tab; receive playback and explicitly armed TX are experimental.")
                        Text(AppBuildInfo.summary).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }.navigationTitle("Midland PTT")
            }
            .tabItem { Label("Midland", systemImage: "mic") }.tag(1)
        }
        .onAppear {
            let radio = model.radio
            mic.onEdge = { edge in
                guard midlandArmed, tab == 0 else { return }
                if edge == .down { _ = radio.pressPTT(.midland) } else { radio.releasePTT(.midland) }
            }
            mic.onInvalidated = { radio.disarmTX("Midland link lost or changed"); midlandArmed = false }
        }
        .onChange(of: tab) { next in
            midlandArmed = false; model.radio.disarmTX()
            if next != 1 { audio.close() } else { model.radio.disconnect() }
        }
        .onChange(of: phase) { next in
            if next != .active { midlandArmed = false; model.radio.disarmTX() }
            if next == .background { model.radio.disconnect(); mic.disconnect(); audio.close() }
        }
    }
}
