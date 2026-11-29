import SwiftUI
import RCForbCore
import MidlandPTT

@MainActor
final class RemoteHamsModel: ObservableObject {
    @Published var username = ""
    @Published var password = ""
    @Published var authenticated = false
    @Published var busy = false
    @Published var stations: [RemoteStation] = []
    @Published var error: String?
    @Published var search = ""
    private var passwordMD5: String?
    private var loginUser = ""
    let radio = RadioSession()
    let playback = RadioPlayback()

    init() {
        let audio = playback
        radio.onRXAudio = { [weak audio] packet, codec in audio?.receive(packet, codec: codec) }
        radio.onEnded = { [weak audio] in audio?.stop() }
        let link = radio
        radio.audioEligible = { [weak audio] in audio?.canTransmit == true }
        radio.onTXChanged = { [weak audio] granted in audio?.setTransmit(granted) }
        audio.onMicLost = { [weak link] in link?.disarmTX("Audio route lost") }
        audio.onEncoded = { [weak link] packet,time in link?.sendTXAudio(packet,capturedAt:time) }
    }

    func connect(_ station: RemoteStation) {
        guard authenticated, let hash = passwordMD5 else { return }
        radio.connect(station: station, user: loginUser, passwordMD5: hash)
    }
    private let api = RemoteHamsClient()
    private var generation = 0
    private var task: Task<Void, Never>?

    func login() {
        guard !busy, !username.isEmpty, !password.isEmpty else { return }
        generation += 1
        let token = generation
        let user = username
        let hash = RemoteHamsProtocol.md5(password)
        password = ""
        busy = true
        error = nil
        task = Task {
            do {
                try await api.authenticate(user: user, passwordMD5: hash)
                guard token == generation, !Task.isCancelled else { return }
                passwordMD5 = hash
                loginUser = user
                authenticated = true
                busy = false
                refresh()
            } catch {
                guard token == generation, !Task.isCancelled else { return }
                self.error = error.localizedDescription
                busy = false
            }
        }
    }

    func refresh() {
        guard authenticated, !busy else { return }
        generation += 1
        let token = generation
        busy = true
        error = nil
        task = Task {
            do {
                let fetched = try await api.stations()
                guard token == generation, !Task.isCancelled else { return }
                // Duplicate IDs can occur in a remote feed. Keep the first entry.
                var seen = Set<String>()
                stations = fetched.filter { seen.insert($0.id).inserted }
            } catch {
                guard token == generation, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            if token == generation { busy = false }
        }
    }

    func logout() {
        radio.disconnect()
        loginUser = ""
        generation += 1
        task?.cancel()
        task = nil
        passwordMD5 = nil
        password = ""
        stations = []
        authenticated = false
        busy = false
        error = nil
    }

    var filtered: [RemoteStation] {
        guard !search.isEmpty else { return stations }
        return stations.filter { station in
            [station.name, station.radioModel, station.country, station.grid, station.description]
                .contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }
}

struct RemoteHamsView: View {
    @ObservedObject var model: RemoteHamsModel
    @ObservedObject var mic: MidlandBluetooth
    @Binding var midlandArmed: Bool
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            if model.authenticated {
                List {
                    if let error = model.error { Text(error).foregroundStyle(.red) }
                    if model.busy { ProgressView("Loading stations…") }
                    if !model.busy && model.stations.isEmpty {
                        Text("No online stations returned. Try Refresh.")
                    }
                    Section("\(model.filtered.count) online stations") {
                        ForEach(model.filtered) { station in
                            NavigationLink {
                                Form {
                                    Section("Station") {
                                        Text(station.name)
                                        Text(station.radioModel)
                                        Text(station.description)
                                        Text(station.country + " " + station.grid)
                                        Text("Host: " + station.host)
                                        Text("Command port: \(station.port)")
                                        Text("VoIP port: \(station.voipPort)")
                                    }
                                    RadioConnectionPanel(station: station, session: model.radio, playback: model.playback, mic: mic, midlandArmed: $midlandArmed) {
                                        model.connect(station)
                                    }
                                }.navigationTitle(station.name)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(station.name).font(.headline)
                                    Text([station.radioModel, station.country, station.grid].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    if !station.description.isEmpty { Text(station.description).font(.caption).lineLimit(2) }
                                }
                            }
                        }
                    }
                }
                .searchable(text: $model.search, prompt: "Search stations")
                .navigationTitle("RCForb stations")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) { Button("Sign out") { model.logout() } }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }.disabled(model.busy)
                    }
                }
            } else {
                Form {
                    Section("RemoteHams account") {
                        TextField("Username", text: $model.username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $model.password).textContentType(.password)
                        Button("Sign in") { model.login() }
                            .disabled(model.busy || model.username.isEmpty || model.password.isEmpty)
                        if model.busy { ProgressView("Signing in…") }
                        if let error = model.error { Text(error).foregroundStyle(.red) }
                    }
                    Section("About this preview") {
                        Text("Login, station discovery and receive-only connection diagnostics. The Midland tab tests physical PTT without transmitting.")
                        Text("Passwords are not stored. Authentication uses HTTPS; the legacy public station feed uses HTTP.").font(.caption)
                    }
                }
                .navigationTitle("RCForb")
            }
        }
        .onChange(of: phase) { next in if next != .active { model.radio.disconnect() } }
        .onDisappear { model.radio.disconnect() }
    }
}

struct RadioConnectionPanel: View {
    let station: RemoteStation
    @ObservedObject var session: RadioSession
    @ObservedObject var playback: RadioPlayback
    @ObservedObject var mic: MidlandBluetooth
    @Binding var midlandArmed: Bool
    let connect: () -> Void
    @State private var confirm = false
    @State private var confirmTX = false
    @GestureState private var touchHeld = false
    var body: some View {
        Section("Radio connection") {
            Text(session.status)
            if session.active {
                Text(session.stationName + " · " + session.transport)
                Text("Commands: \(session.receivedCommands) · Audio packets: \(session.audioPackets)")
                if !session.frequency.isEmpty { Text("Frequency: " + session.frequency) }
                Button("Disconnect", role: .destructive) { session.disconnect() }
            } else {
                Button("Connect (diagnostic)") { confirm = true }
            }
            if session.active {
                Button(playback.enabled ? "Mute receiver" : "Enable receive audio") {
                    if playback.enabled { playback.stop() } else { playback.start() }
                }
                Text(playback.status)
                Text("Output: " + playback.route)
                Text("Decoded: \(playback.decoded) · Dropped: \(playback.dropped)")
                Slider(value: $playback.volume, in: 0...1)
                Text("Choose your Bluetooth speaker in iOS Control Centre.").font(.caption)
            }
            if session.active && session.serverStateReceived { RadioControlsView(session: session) }
            if session.active && session.serverStateReceived {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Experimental TX — dummy-load testing only").font(.headline)
                    Button("Configure live HFP audio") { session.disarmTX(); playback.configureHFP() }
                    ForEach(playback.hfpDevices.keys.sorted(), id: \.self) { id in
                        Button((playback.hfpDevices[id] ?? id) + (playback.selectedHFP == id ? " ✓" : "")) {
                            session.disarmTX(); playback.selectHFP(id)
                        }
                    }
                    Button("Check live microphone") { playback.prepareMic(session.codec) }.disabled(playback.selectedHFP == nil || playback.micReady)
                    Text(playback.micStatus).font(.caption)
                    Text(session.txStatus).font(.caption)
                    Button(session.txArmed ? "Disarm TX" : "Arm TX") {
                        if session.txArmed { session.disarmTX(); midlandArmed = false }
                        else { confirmTX = true }
                    }.disabled(!session.txArmed && (!session.canArmTX || !playback.canTransmit))
                    Toggle("Use physical Midland PTT", isOn: $midlandArmed)
                        .disabled(!midlandArmed && (!session.txArmed || !mic.connected || !mic.verified || mic.pressed))
                    Text(session.txGranted ? "TX granted" : "Hold to talk")
                        .frame(maxWidth: .infinity).padding()
                        .background(session.txGranted ? Color.red : Color.gray.opacity(0.2))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).updating($touchHeld) { _,state,_ in state = true })
                        .onChange(of: touchHeld) { held in
                            if held && !midlandArmed { _ = session.pressPTT(.touch) }
                            else { session.releasePTT(.touch) }
                        }
                        .allowsHitTesting(session.txArmed && !midlandArmed)
                    Button("Emergency release", role: .destructive) { session.disarmTX(); midlandArmed = false }
                    Text("Confirm the selected HFP input belongs to your Midland. Server-side timeout is required if connectivity fails.").font(.caption)
                }
                .buttonStyle(.borderless)
                .onChange(of: session.txArmed) { armed in if !armed { midlandArmed = false } }
                .onChange(of: midlandArmed) { armed in if !armed { session.releasePTT(.midland) } }
                .alert("Enable experimental transmission?", isPresented: $confirmTX) {
                    Button("Arm on authorised dummy-load station") { session.armTX() }
                    Button("Cancel",role:.cancel) {}
                } message: { Text("Only use a station you are authorised to operate. Verify the microphone and use a dummy load for the first tests.") }
            }
        }
        .confirmationDialog("Connect to this station?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Connect to trusted station") { connect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Legacy RCForb station links are not encrypted. The station receives your username and password hash. Connect only to a station you trust; the public directory is not authenticated.")
        }
        .onDisappear { midlandArmed = false; if session.active && session.stationName == station.name { session.disconnect() } }
    }
}

struct RadioControlsView: View {
    @ObservedObject var session: RadioSession
    @State private var inputA = ""
    @State private var inputB = ""
    @State private var step = 100
    var body: some View {
        let state = session.radioState
        VStack(alignment: .leading, spacing: 12) {
            Text(state.radioName.isEmpty ? "Remote radio" : state.radioName).font(.headline)
            Text("Station access: " + state.access.rawValue).font(.caption)
            Text(state.pttGranted ? "Server PTT grant reported" : "No server PTT grant").font(.caption)
            VStack(alignment: .leading, spacing: 4) {
                Text("VFO A").font(.caption)
                Text(state.frequencyA.map { String(format: "%.6f MHz", Double($0)/1e6) } ?? "—")
                    .font(.system(.title2, design: .monospaced)).bold()
                ProgressView(value: state.meterA, total: 19)
                Text(state.meterALabel).font(.caption)
            }
            if let b = state.frequencyB {
                Text("VFO B   " + String(format: "%.6f MHz", Double(b)/1e6)).font(.system(.body, design: .monospaced))
                ProgressView(value: state.meterB, total: 19)
                Text(state.meterBLabel).font(.caption)
            }
            Picker("Step (Hz)", selection: $step) {
                ForEach([10,100,1000,5000,10000], id: \.self) { Text(String($0)).tag($0) }
            }
            HStack {
                Button("−") { if let hz = state.frequencyA { session.tune(hz-step) } }.buttonStyle(.bordered)
                Button("+") { if let hz = state.frequencyA { session.tune(hz+step) } }.buttonStyle(.bordered)
                TextField("VFO A Hz", text: $inputA).keyboardType(.numberPad)
                Button("Set A") { if let hz = Int(inputA) { session.tune(hz) } }.buttonStyle(.bordered)
            }.disabled(!state.canTune || state.frequencyA == nil)
            if state.frequencyB != nil {
                HStack {
                    TextField("VFO B Hz", text: $inputB).keyboardType(.numberPad)
                    Button("Set B") { if let hz = Int(inputB) { session.tune(hz, vfoB: true) } }.buttonStyle(.bordered)
                }.disabled(!state.canTune)
            }
            ForEach(state.dropdowns.keys.sorted(), id: \.self) { name in
                if let choices = state.choices[name], choices.contains(where: { state.dropdownCommand(name,value:$0) != nil }) {
                    Menu(name + ": " + (state.dropdowns[name] ?? "")) {
                        ForEach(Array(Set(choices)).sorted(), id: \.self) { value in
                            Button(value) { session.selectDropdown(name, value: value) }
                        }
                    }
                } else {
                    LabeledContent(name, value: state.dropdowns[name] ?? "")
                }
            }
            if !state.canTune { Text("Tuning requires confirmed radio-open status and no active TX indication.").font(.caption).foregroundStyle(.secondary) }
            ForEach(state.meters.keys.sorted(), id: \.self) { name in
                LabeledContent(name, value: String(format: "%.1f", state.meters[name] ?? 0))
            }
            ForEach(state.sliders.keys.sorted(), id: \.self) { name in
                LabeledContent(name, value: String(format: "%.1f", state.sliders[name] ?? 0))
            }
            ForEach(state.statuses.keys.sorted(), id: \.self) { name in
                Label(name, systemImage: state.statuses[name] == true ? "circle.fill" : "circle")
            }
            ForEach(state.messages.keys.sorted(), id: \.self) { name in
                LabeledContent(name, value: state.messages[name] ?? "")
            }
        }
    }
}
