import SwiftUI
import UIKit
import MidlandPTT

struct ContentView: View {
    @StateObject private var mic = MidlandBluetooth()
    @StateObject private var audio = MidlandAudio()
    @State private var tab = 0
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TabView(selection: $tab) {
            RemoteHamsView()
                .tabItem { Label("RCForb", systemImage: "radio") }.tag(0)
            NavigationStack {
                List {
                    Section("Midland diagnostics — no RF transmission") {
                        Text(mic.status)
                        Text("Last packet: " + mic.lastPacket).font(.caption.monospaced())
                        Text(mic.verified ? "PTT pair detected" : "Press/release test required")
                        Toggle("Reverse PTT", isOn: $mic.reversed)
                        Button("Scan for microphone") { mic.scan() }
                        Button("Disconnect", role: .destructive) { mic.disconnect() }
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
                        Text("Experimental GATT diagnostic. Login, lobby and receive-only connection diagnostics are available in the RCForb tab; receive playback is experimental and transmit control is not yet implemented.")
                    }
                }.navigationTitle("Midland PTT")
            }
            .tabItem { Label("Midland", systemImage: "mic") }.tag(1)
        }
        .onChange(of: tab) { next in
            if next != 1 { audio.close() }
        }
        .onChange(of: phase) { next in
            if next != .active { mic.disconnect(); audio.close() }
        }
    }
}
