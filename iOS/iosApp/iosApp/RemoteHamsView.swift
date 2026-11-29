import SwiftUI
import RCForbCore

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
    @StateObject private var model = RemoteHamsModel()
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
                                    RadioConnectionPanel(station: station, session: model.radio, playback: model.playback) {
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
    let connect: () -> Void
    @State private var confirm = false
    var body: some View {
        Section("Receive-only connection test") {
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
            Text("Receive only. Tuning and PTT are disabled.").font(.caption)
        }
        .confirmationDialog("Connect to this station?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Connect to trusted station") { connect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Legacy RCForb station links are not encrypted. The station receives your username and password hash. Connect only to a station you trust; the public directory is not authenticated.")
        }
        .onDisappear { if session.active && session.stationName == station.name { session.disconnect() } }
    }
}
