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
    @Environment(\.scenePhase) private var phase

    private var report: String {
        let observation = mic.observation
        let ack = mic.registrationStatus.map { String(format: "0x%02X", $0) } ?? "Not received"
        return [
            AppBuildInfo.summary, mic.status, "Registration reply: " + ack,
            "Presses: \(observation.presses)  Releases: \(observation.releases)",
            "Held: \(mic.pressed)  Cleared on disconnect: \(observation.clearedOnDisconnect)"
        ].joined(separator: "\n") + "\n" + mic.characteristicReport.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Midland connection") {
                    Text(mic.status)
                    LabeledContent("Registration reply", value: mic.registrationStatus.map {
                        String(format: "0x%02X", $0)
                    } ?? "Not received")
                    Button("Scan for DUAL MIKE") { mic.scan() }
                    ForEach(mic.devices) { device in
                        Button(device.name) { mic.connect(device.id) }
                    }
                    Button("Disconnect Midland", role: .destructive) { mic.disconnect() }
                }

                Section("Lower digital PTT") {
                    LabeledContent("Button", value: mic.pressed ? "Held" : "Released")
                    LabeledContent("Presses", value: "\(mic.observation.presses)")
                    LabeledContent("Releases", value: "\(mic.observation.releases)")
                    LabeledContent("Held state cleared on disconnect",
                                   value: mic.observation.clearedOnDisconnect ? "Observed" : "Pending")
                    Text("After a successful registration reply, press and release once. Then hold the button and tap Disconnect Midland before releasing it.")
                        .font(.caption)
                }

                Section("Bluetooth report") {
                    Button("Copy report") { UIPasteboard.general.string = report }
                    Text(report).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            .navigationTitle("Midland PTT Test")
        }
        .onChange(of: phase) { next in
            if next == .background { mic.disconnect() }
        }
    }
}
