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


private let chassis = Color(red: 15/255, green: 15/255, blue: 26/255)
private let panel = Color(red: 26/255, green: 42/255, blue: 58/255)
private let accent = Color(red: 0, green: 180/255, blue: 216/255)
private let readout = Color(red: 200/255, green: 216/255, blue: 232/255)

struct RemoteHamsView: View {
    @ObservedObject var model: RemoteHamsModel
    @ObservedObject var mic: MidlandBluetooth
    @Binding var midlandArmed: Bool
    @State private var selected: RemoteStation?
    @State private var favoritesOnly = false
    @AppStorage("favoriteStationIDs") private var savedIDs = ""
    @State private var settings = false
    @Environment(\.scenePhase) private var phase
    private var favorites: Set<String> { Set(savedIDs.components(separatedBy: "\n")) }
    private var visible: [RemoteStation] { model.filtered.filter { !favoritesOnly || favorites.contains($0.id) } }
    var body: some View {
        NavigationStack {
            Group {
                if !model.authenticated {
                    Form {
                        Section("RemoteHams account") {
                            TextField("Username",text:$model.username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                            SecureField("Password",text:$model.password).textContentType(.password)
                            Button("Sign in") { model.login() }.disabled(model.busy || model.username.isEmpty || model.password.isEmpty)
                            if model.busy { ProgressView("Signing in…") }
                            if let error = model.error { Text(error).foregroundStyle(.red) }
                        }
                        Section("M9XDT RemoteLink") { Text("Independent RCForb-compatible client. Credentials are not stored. Public station metadata uses HTTP.").font(.caption) }
                    }.navigationTitle("RemoteLink")
                } else if let station = selected {
                    RadioDashboard(station:station,session:model.radio,playback:model.playback,mic:mic,midlandArmed:$midlandArmed,
                        favorite:favorites.contains(station.id),toggleFavorite:{ toggle(station.id) },
                        connect:{ model.connect(station) },back:{ midlandArmed=false;model.radio.disconnect();selected=nil })
                    .id(station.id)
                    .navigationTitle("Radio").navigationBarTitleDisplayMode(.inline)
                } else {
                    VStack(spacing:0) {
                        Picker("Stations",selection:$favoritesOnly) {
                            Text("All online").tag(false); Text("My stations").tag(true)
                        }.pickerStyle(.segmented).padding(10)
                        if let error = model.error { Text(error).foregroundStyle(.red).padding() }
                        if model.busy { ProgressView("Loading stations…").padding() }
                        List {
                            ForEach(visible) { station in
                                HStack {
                                    Button {
                                        selected=station
                                    } label: {
                                        VStack(alignment:.leading,spacing:4) {
                                            Text(station.name).font(.headline)
                                            Text([station.radioModel,station.country,station.grid].filter{ !$0.isEmpty }.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                                            if !station.description.isEmpty { Text(station.description).font(.caption).lineLimit(2) }
                                        }.frame(maxWidth:.infinity,alignment:.leading)
                                    }.buttonStyle(.plain)
                                    Button { toggle(station.id) } label: {
                                        Image(systemName:favorites.contains(station.id) ? "star.fill" : "star").foregroundStyle(.yellow)
                                    }.buttonStyle(.borderless).accessibilityLabel("Save station")
                                }
                            }
                            if !model.busy && visible.isEmpty { Text("No matching stations") }
                        }.listStyle(.plain)
                        Text("\(visible.count) stations · tap to open radio").font(.caption).foregroundStyle(.secondary).padding(6)
                    }
                    .searchable(text:$model.search,prompt:"Search callsign, radio or country")
                    .navigationTitle("Station lobby")
                    .toolbar {
                        ToolbarItem(placement:.navigationBarLeading) { Button("Sign out") { model.logout(); selected=nil } }
                        ToolbarItemGroup(placement:.navigationBarTrailing) {
                            Button { model.refresh() } label: { Image(systemName:"arrow.clockwise") }.disabled(model.busy)
                            Button { settings=true } label: { Image(systemName:"gearshape") }
                        }
                    }
                }
            }
        }
        .sheet(isPresented:$settings) {
            NavigationStack {
                Form {
                    Section("Account") { LabeledContent("Callsign",value:model.username); Button("Sign out") { model.logout(); selected=nil; settings=false } }
                    Section("Station preferences") { Toggle("Show saved stations only",isOn:$favoritesOnly); Button("Clear saved stations",role:.destructive) { savedIDs="" } }
                    Section("Build") { Text(AppBuildInfo.summary).font(.caption.monospaced()).textSelection(.enabled) }
                    Section("About") { Text("M9XDT RemoteLink · iOS preview"); Text("Original RCForb: Ramon E. Tristani. Midland integration: Craig M (M9XDT).") }
                }.navigationTitle("Settings").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { settings=false } } }
            }
        }
        .onChange(of:phase) { next in if next != .active { midlandArmed=false;model.radio.disarmTX() }; if next == .background { model.radio.disconnect() } }
        .onDisappear { midlandArmed=false; model.radio.disconnect() }
    }
    private func toggle(_ id:String) {
        var values=favorites; values.remove("")
        if values.contains(id) { values.remove(id) } else { values.insert(id) }
        savedIDs=values.sorted().joined(separator:"\n")
    }
}

private struct RadioDashboard: View {
    let station: RemoteStation
    @ObservedObject var session: RadioSession
    @ObservedObject var playback: RadioPlayback
    @ObservedObject var mic: MidlandBluetooth
    @Binding var midlandArmed: Bool
    let favorite: Bool
    let toggleFavorite: ()->Void
    let connect: ()->Void
    let back: ()->Void
    @State private var confirm=false
    @State private var confirmTX=false
    @State private var settings=false
    @State private var chat=false
    @State private var chatText=""
    @State private var step=100
    @State private var inputA=""
    @State private var inputB=""
    @GestureState private var held=false
    var body: some View {
        let state=session.radioState
        VStack(spacing:6) {
            HStack {
                Button(action:back) { Label("Lobby",systemImage:"chevron.left") }
                Spacer()
                Button(action:toggleFavorite) { Image(systemName:favorite ? "star.fill" : "star") }
                Button { chat=true } label: { Image(systemName:"bubble.left.and.bubble.right") }
                Button { session.disarmTX(); midlandArmed=false;settings=true } label: { Image(systemName:"gearshape") }
            }.padding(.horizontal,10).padding(.top,4)
            HStack {
                VStack(alignment:.leading) {
                    Text(station.name).font(.headline).lineLimit(1)
                    Text(session.active ? session.transport+" · "+state.access.rawValue : station.radioModel).font(.caption)
                }
                Spacer()
                Button(session.active ? "Disconnect" : "Connect") {
                    if session.active { session.disconnect() } else { confirm=true }
                }.buttonStyle(.borderedProminent)
            }.padding(10).background(panel)
            Text(session.status).font(.caption).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,10)
            ScrollView {
                VStack(spacing:8) {
                    ViewThatFits(in:.horizontal) {
                        HStack(alignment:.top,spacing:8) { vfo(state,false); vfo(state,true) }
                        VStack(spacing:8) { vfo(state,false); vfo(state,true) }
                    }
                    VStack(alignment:.leading,spacing:6) {
                        Text("TUNING STEP").font(.caption)
                        Picker("Step",selection:$step) { ForEach([10,100,1000,5000,10000],id:\.self) { Text($0<1000 ? "\($0) Hz" : "\($0/1000)k").tag($0) } }.pickerStyle(.segmented)
                        if !state.canTune { Text("Tuning locked until station confirms access.").font(.caption).foregroundStyle(.secondary) }
                    }.padding(10).background(panel).cornerRadius(7)
                    VStack(alignment:.leading,spacing:6) {
                        Text("MODE & FILTERS").font(.caption)
                        if state.dropdowns.isEmpty { Text("Awaiting radio configuration").font(.caption) }
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:130),spacing:6)],spacing:6) {
                            ForEach(state.dropdowns.keys.sorted(),id:\.self) { name in
                                Menu {
                                    ForEach(Array(Set(state.choices[name] ?? [])).sorted(),id:\.self) { value in
                                        Button(value) { session.selectDropdown(name,value:value) }
                                    }
                                } label: {
                                    VStack(alignment:.leading){ Text(name).font(.caption);Text(state.dropdowns[name] ?? "").font(.headline) }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.bordered).disabled(!state.canTune || !((state.choices[name] ?? []).contains{state.dropdownCommand(name,value:$0) != nil}))
                            }
                        }
                    }.padding(10).background(panel).cornerRadius(7)
                    VStack(alignment:.leading,spacing:6) {
                        Text("CONTROLS").font(.caption)
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:80),spacing:5)],spacing:5) {
                            ForEach(state.buttons.keys.sorted().filter{ !["TX","TXd"].contains($0) },id:\.self) { name in
                                Button(name) { session.toggleButton(name) }.buttonStyle(.borderedProminent).tint((state.buttons[name] ?? 0) != 0 ? accent : chassis).disabled(state.buttonCommand(name)==nil)
                            }
                        }
                        if state.buttons.isEmpty { Text("Awaiting server controls").font(.caption) }
                    }.padding(10).background(panel).cornerRadius(7)
                    VStack(alignment:.leading,spacing:6) {
                        Text("ADJUSTMENTS").font(.caption)
                        ForEach(state.sliders.keys.sorted(),id:\.self) { name in
                            if let range=state.ranges[name], state.sliderCommand(name,value:state.sliders[name] ?? range.minimum) != nil {
                                RadioAdjustment(name:name,value:state.sliders[name] ?? range.minimum,range:range) { value in session.adjust(name,value:value) }
                            } else { LabeledContent(name,value:String(format:"%.1f",state.sliders[name] ?? 0)) }
                        }
                        HStack {
                            Button(playback.enabled ? "Mute RX" : "Enable RX") { if playback.enabled { session.disarmTX();playback.stop() } else { playback.start() } }.disabled(!session.active)
                            Slider(value:$playback.volume,in:0...1)
                        }
                        Text(playback.route).font(.caption)
                    }.padding(10).background(panel).cornerRadius(7)
                    VStack(alignment:.leading,spacing:5) {
                        Text("STATUS & METERS").font(.caption)
                        ForEach(state.meters.keys.sorted(),id:\.self) { name in LabeledContent(name,value:String(format:"%.1f",state.meters[name] ?? 0)) }
                        ForEach(state.messages.keys.sorted(),id:\.self) { name in LabeledContent(name,value:state.messages[name] ?? "") }
                        ForEach(state.statuses.keys.sorted(),id:\.self) { name in Label(name,systemImage:state.statuses[name] == true ? "circle.fill" : "circle") }
                        Text("Commands \(session.receivedCommands) · Audio \(session.audioPackets)").font(.caption)
                    }.padding(10).background(panel).cornerRadius(7)
                }.padding(.horizontal,8)
            }
            HStack {
                Button("Request tune") { session.sendChat("May I tune the remote?");chat=true }.disabled(!session.active)
                Spacer()
                Button(session.txArmed ? "Disarm TX" : "TX setup") {
                    session.disarmTX();midlandArmed=false;settings=true
                }
                Button("Release",role:.destructive) { session.disarmTX();midlandArmed=false }
            }.buttonStyle(.bordered).font(.caption).padding(.horizontal,8)
            Text(session.txStatus).font(.caption)
            Text(session.txGranted ? "TRANSMITTING" : midlandArmed ? "MIDLAND PTT" : "PUSH TO TALK")
                .font(.headline).frame(maxWidth:.infinity).padding(14)
                .background(session.txGranted ? Color.red : Color(red:0.45,green:0.10,blue:0.12))
                .cornerRadius(8).opacity(session.txArmed ? 1 : 0.55).padding(.horizontal,8)
                .gesture(DragGesture(minimumDistance:0).updating($held) { _,value,_ in value=true })
                .onChange(of:held) { down in if down && !midlandArmed { _=session.pressPTT(.touch) } else { session.releasePTT(.touch) } }
                .allowsHitTesting(session.txArmed && !midlandArmed)
        }.padding(.bottom,6).background(chassis).foregroundStyle(readout).tint(accent).preferredColorScheme(.dark)
        .confirmationDialog("Connect to \(station.name)?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Connect to trusted station") { connect() }
            Button("Cancel",role:.cancel) {}
        } message: { Text("Legacy station traffic is unencrypted outside a VPN. Connect only to a trusted station.") }
        .sheet(isPresented:$settings) { settingsView }
        .sheet(isPresented:$chat) { NavigationStack {
            VStack {
                List(session.chatLines,id:\.self) { Text($0).font(.caption) }
                HStack { TextField("Message",text:$chatText).textFieldStyle(.roundedBorder);Button("Send") { session.sendChat(chatText);chatText="" }.disabled(chatText.isEmpty || !session.active) }.padding()
            }.navigationTitle("Station chat").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { chat=false } } }
        }}
        .onChange(of:session.active) { active in if active && !playback.enabled { playback.start() } }
        .onChange(of:session.txArmed) { armed in if !armed { midlandArmed=false } }
        .onChange(of:midlandArmed) { armed in if !armed { session.releasePTT(.midland) } }
        .onDisappear { session.disarmTX();midlandArmed=false;session.disconnect() }
    }
    private func vfo(_ state:RadioSnapshot,_ b:Bool)->some View {
        let hz=b ? state.frequencyB : state.frequencyA
        let meter=b ? state.meterB : state.meterA
        let label=b ? state.meterBLabel : state.meterALabel
        return VStack(alignment:.leading,spacing:7) {
            Text(b ? "VFO B" : "VFO A").font(.caption.bold())
            Text(hz.map{String(format:"%.6f",Double($0)/1e6)} ?? "—.———.———").font(.system(size:29,weight:.semibold,design:.monospaced)).foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.6)
            Text("MHz").font(.caption2)
            ProgressView(value:meter,total:19).tint(.green)
            Text(label.isEmpty ? "S —" : label).font(.caption)
            HStack {
                Button("−") { if let hz=hz { session.tune(hz-step,vfoB:b) } }
                Spacer()
                ZStack {
                    Circle().fill(panel).overlay(Circle().stroke(accent,lineWidth:2)).frame(width:58,height:58)
                    Capsule().fill(accent).frame(width:3,height:16).offset(y:-18)
                    Text("TUNE").font(.caption2)
                }.gesture(DragGesture().onEnded{ value in
                    if let hz=hz { let delta=Int((value.translation.width-value.translation.height)/16);session.tune(hz+max(-50,min(50,delta))*step,vfoB:b) }
                })
                Spacer()
                Button("+") { if let hz=hz { session.tune(hz+step,vfoB:b) } }
            }.buttonStyle(.bordered).disabled(!state.canTune || hz==nil)
            HStack {
                TextField("Frequency Hz",text:b ? $inputB : $inputA).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Button("Set") { if let value=Int(b ? inputB : inputA) { session.tune(value,vfoB:b) } }
            }.disabled(!state.canTune || hz==nil)
        }.padding(10).frame(minWidth:150,maxWidth:.infinity).background(panel).cornerRadius(7)
    }
    private var settingsView:some View {
        NavigationStack {
            Form {
                Section("Station") {
                    Text(station.name);Text(station.host)
                    LabeledContent("Command port",value:String(station.port));LabeledContent("Audio port",value:String(station.voipPort))
                }
                Section("Receiver") { Text(playback.status);Text(playback.route);LabeledContent("Decoded",value:String(playback.decoded));LabeledContent("Dropped",value:String(playback.dropped));LabeledContent("Underruns",value:String(playback.underruns));LabeledContent("Decoder errors",value:String(playback.decodeErrors));LabeledContent("Queue drops",value:String(playback.queueDrops));LabeledContent("Engine drops",value:String(playback.engineDrops));LabeledContent("Codec",value:playback.receiveCodec);LabeledContent("Packet duration",value:String(playback.packetMilliseconds)+" ms");LabeledContent("Queued audio",value:String(playback.queuedMilliseconds)+" ms") }
                Section("Midland / live microphone") {
                    Text(mic.status);Button("Scan for Midland") { mic.scan() }
                    ForEach(mic.devices) { device in Button(device.name) { session.disarmTX();mic.connect(device.id) } }
                    Toggle("Reverse PTT",isOn:$mic.reversed)
                    Button("Disconnect Midland",role:.destructive) { session.disarmTX();mic.disconnect() }
                    Button("Use iPhone microphone") { session.disarmTX();midlandArmed=false;playback.configurePhoneMic(session.codec) }.disabled(!session.active)
                    Button("Configure live HFP audio") { session.disarmTX();playback.configureHFP() }.disabled(!session.active)
                    ForEach(playback.hfpDevices.keys.sorted(),id:\.self) { id in
                        Button((playback.hfpDevices[id] ?? id)+(playback.selectedHFP == id ? " ✓" : "")) { session.disarmTX();playback.selectHFP(id) }
                    }
                    Button("Check live microphone") { playback.prepareMic(session.codec) }.disabled(!session.active || playback.selectedHFP==nil || playback.micReady)
                    Text(playback.micStatus).font(.caption)
                    ProgressView(value:Double(min(1,playback.microphoneLevel*5)))
                    Text("TX audio packets encoded: \(playback.encodedPackets)").font(.caption)
                }
                Section("Transmission — experimental") {
                    Button(session.txArmed ? "Disarm TX" : "Arm TX") { if session.txArmed { session.disarmTX() } else { confirmTX=true } }.disabled(!session.txArmed && (!session.canArmTX || !playback.canTransmit))
                    Toggle("Physical Midland PTT",isOn:$midlandArmed).disabled(!midlandArmed && (!session.txArmed || !mic.connected || !mic.verified || mic.pressed))
                    Text("Use an authorised dummy-load station and verify HFP input. Server-side TX timeout required.").font(.caption)
                }
            }.navigationTitle("Radio settings")
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { settings=false } } }
                .alert("Enable experimental transmission?",isPresented:$confirmTX) { Button("Arm on dummy load"){session.armTX()};Button("Cancel",role:.cancel){} } message:{Text("Only test with permission and verified microphone routing.")}
        }
    }
}
private struct RadioAdjustment:View {
    let name:String
    let value:Double
    let range:RadioSnapshot.SliderRange
    let commit:(Double)->Void
    @State private var draft:Double?
    var body:some View {
        VStack(alignment:.leading) {
            Text(name+" · "+String(format:"%.1f",draft ?? value)).font(.caption)
            Slider(value:Binding(get:{min(range.maximum,max(range.minimum,draft ?? value))},set:{draft=$0}),in:range.minimum...range.maximum,onEditingChanged:{editing in
                if !editing,let value=draft { commit(value);draft=nil }
            })
        }
    }
}
