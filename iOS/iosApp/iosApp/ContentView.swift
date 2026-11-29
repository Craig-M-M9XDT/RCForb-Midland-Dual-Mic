import SwiftUI
import UIKit
import Shared
import MidlandPTT

struct ComposeView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        MainViewControllerKt.MainViewController()
    }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

struct ContentView: View {
    @StateObject private var mic = MidlandBluetooth()
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TabView {
            RemoteHamsView()
                .tabItem { Label("RCForb", systemImage: "radio") }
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
                    Section("About") {
                        Text("Experimental GATT diagnostic. Login, lobby and receive-only connection diagnostics are available in the RCForb tab; audio playback and transmit control are not yet implemented.")
                    }
                }.navigationTitle("Midland PTT")
            }
            .tabItem { Label("Midland", systemImage: "mic") }
        }
        .onChange(of: phase) { next in
            if next != .active { mic.disconnect() }
        }
    }
}
