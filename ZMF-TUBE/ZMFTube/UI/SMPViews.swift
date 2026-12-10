import SwiftUI
import SceneKit
import AVKit

// MARK: - Control room

struct SMPControlRoomView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var smp = SMPStore.shared
    @State private var editing: SMPCreator?
    @State private var adding = false
    @State private var confirmReset = false
    @State private var reviveTarget: SMPRow?

    private var activeCount: Int { smp.state.creators.filter { $0.active }.count }

    var body: some View {
        List {
            serverSection
            if smp.running { liveSection }
            creatorsSection
            if !smp.rows.filter({ $0.eliminated }).isEmpty { eliminatedSection }
            eventsSection
            takesSection
            notesSection
        }
        .navigationTitle("Lifesteal SMP — Season 1")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { c in NavigationStack { SMPCreatorEditor(creator: c, isNew: false) } }
        .sheet(isPresented: $adding) {
            NavigationStack { SMPCreatorEditor(creator: SMPCreator(name: "", personality: ""), isNew: true) }
        }
        .alert("Lifesteal SMP", isPresented: Binding(get: { smp.notice != nil }, set: { if !$0 { smp.notice = nil } })) {
            Button("OK") { smp.notice = nil }
        } message: { Text(smp.notice ?? "") }
        .confirmationDialog("Delete the Season 1 world, all hearts and all memories?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset season", role: .destructive) { smp.resetSeason() }
        }
        .confirmationDialog("Who gives up a heart to revive \(reviveTarget?.name ?? "")?", isPresented: Binding(get: { reviveTarget != nil }, set: { if !$0 { reviveTarget = nil } }), titleVisibility: .visible) {
            ForEach(smp.rows.filter { !$0.eliminated && $0.hearts > 1 }) { r in
                Button("\(r.name) (\(r.hearts) hearts)") {
                    if let t = reviveTarget { Task { await smp.revive(t.name, by: r.name) } }
                }
            }
        }
    }

    private var serverSection: some View {
        Section {
            if !EngineBridge.isLinked {
                UnavailableNote(title: "Game engine missing from this build",
                                detail: "The ZMF Engine framework was not linked when this IPA was built, so the server cannot start.",
                                status: .incomplete)
            } else {
                HStack {
                    Circle().fill(smp.running ? Color.green : ZMF.muted).frame(width: 10, height: 10)
                    Text(smp.starting ? "Starting…" : (smp.running ? "Server running on this iPhone" : "Server stopped"))
                    Spacer()
                    Button(smp.running ? "Stop" : "Start") {
                        Task { if smp.running { await smp.stop() } else { await smp.start() } }
                    }
                    .buttonStyle(.borderedProminent).tint(smp.running ? .gray : ZMF.red)
                    .disabled(smp.starting)
                }
                if let e = smp.lastError { Text(e).font(.caption).foregroundStyle(.red) }
                LabeledContent("AI players", value: "\(smp.onlineNames.count) online · \(activeCount) of \(EngineBridge.maxAIPlayers) enabled")
                LabeledContent("POV recordings", value: "\(smp.recording.count) of \(EngineBridge.maxRecordings)")
                LabeledContent("Brains", value: smp.brainMode)
                Toggle("Use the on-device language model", isOn: $smp.state.useLanguageModel)
                Toggle("Let Minecraft Bedrock \(EngineBridge.minecraftVersion) join over Wi-Fi", isOn: $smp.state.allowLAN)
                    .disabled(smp.running)
                if !smp.brainStatus.isEmpty { Text(smp.brainStatus).font(.caption).foregroundStyle(ZMF.muted) }
            }
        } header: { Text("Server") } footer: {
            Text("The world runs only while ZMF TUBE is open on screen. When you leave the app the season is saved and stopped, and it resumes when you come back.")
        }
    }

    private var liveSection: some View {
        Section {
            NavigationLink {
                Protected(reason: "Admin live streams are private until you publish a final cut.") { SMPLiveStreamView() }
            } label: {
                Label("Admin live stream", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(ZMF.red)
            }
        } footer: { Text("Watch any AI player's point of view live. Only you see this; nothing is published from here.") }
    }

    private var creatorsSection: some View {
        Section {
            ForEach(smp.state.creators) { c in
                let row = smp.row(c.name)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(c.name).font(.headline)
                        if let r = row {
                            Text(r.eliminated ? "ELIMINATED" : "\(r.hearts) ♥").font(.caption.bold())
                                .foregroundStyle(r.eliminated ? Color.gray : ZMF.red)
                            Text("\(r.kills) K / \(r.deaths) D").font(.caption).foregroundStyle(ZMF.muted)
                        }
                        Spacer()
                        if smp.running, row?.online == true {
                            Button {
                                Task { await smp.toggleRecording(c.name) }
                            } label: {
                                Image(systemName: smp.recording.contains(c.name) ? "record.circle.fill" : "record.circle")
                                    .foregroundStyle(smp.recording.contains(c.name) ? Color.red : ZMF.muted)
                            }.buttonStyle(.borderless)
                        }
                        Toggle("", isOn: Binding(get: { c.active }, set: { on in Task { await smp.setActive(c.name, on) } })).labelsHidden()
                    }
                    if smp.recording.contains(c.name) {
                        Text("Recording POV · \(String(format: "%.1f", smp.takeFPS[c.name] ?? 0)) fps measured").font(.caption2).foregroundStyle(.red)
                    }
                    if !mindLine(c).isEmpty { Text(mindLine(c)).font(.caption).foregroundStyle(ZMF.muted) }
                    if !c.lastThought.isEmpty {
                        Text("“\(c.lastThought)” — \(c.lastBrain)").font(.caption).italic().foregroundStyle(ZMF.muted)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { editing = c }
                .swipeActions { Button("Delete", role: .destructive) { smp.deleteCreator(c) } }
            }
            Button { adding = true } label: { Label("Add AI creator", systemImage: "plus") }
        } header: { Text("AI creators") } footer: {
            Text("Tap a creator to edit personality and read their memory. The red circle records that creator's point of view.")
        }
    }

    private func mindLine(_ c: SMPCreator) -> String {
        var parts: [String] = []
        if !c.goal.isEmpty { parts.append("Goal: \(c.goal)") }
        if !c.allies.isEmpty { parts.append("Allies: \(c.allies.joined(separator: ", "))") }
        if !c.rivals.isEmpty { parts.append("Rivals: \(c.rivals.joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }

    private var eliminatedSection: some View {
        Section("Eliminated") {
            ForEach(smp.rows.filter { $0.eliminated }) { r in
                HStack {
                    Text(r.name)
                    Spacer()
                    Button("Revive…") { reviveTarget = r }.disabled(!smp.running)
                }
            }
        }
    }

    private var eventsSection: some View {
        Section("What really happened") {
            if smp.state.events.isEmpty { Text("Nothing yet. Start the server.").foregroundStyle(ZMF.muted) }
            ForEach(smp.state.events.suffix(40).reversed()) { e in
                HStack(alignment: .top) {
                    Image(systemName: e.symbol).foregroundStyle(e.kind == "eliminated" ? Color.red : ZMF.muted).frame(width: 22)
                    VStack(alignment: .leading) {
                        Text(e.line).font(.subheadline)
                        Text(e.date, style: .time).font(.caption2).foregroundStyle(ZMF.muted)
                    }
                }
            }
        }
    }

    private var takesSection: some View {
        Section {
            if smp.state.takes.isEmpty { Text("No recordings yet.").foregroundStyle(ZMF.muted) }
            ForEach(smp.state.takes) { t in
                let video = store.video(t.videoID)
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(t.creator) · \(Int(t.seconds)) s · \(String(format: "%.1f", t.fps)) fps").font(.subheadline.bold())
                    Text(t.date, style: .date).font(.caption2).foregroundStyle(ZMF.muted)
                    HStack {
                        if let v = video, let url = AppPaths.media(v.fileName) {
                            NavigationLink("Watch") { SMPTakePlayer(url: url, title: v.title) }
                        }
                        Spacer()
                        if let v = video {
                            if v.visibility == .published {
                                Label("On ZMF TUBE", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                            } else {
                                Button("Publish to ZMF TUBE") { smp.publishTake(t) }.buttonStyle(.bordered).tint(ZMF.red)
                            }
                        }
                    }
                }
                .swipeActions { Button("Delete", role: .destructive) { smp.deleteTake(t) } }
            }
        } header: { Text("Recorded POVs (private until published)") } footer: {
            Text("Each recording is also in your library as a private video, so you can cut several POVs together in the Video editor and publish that final cut instead.")
        }
    }

    private var notesSection: some View {
        Section("Honest status") {
            StatusBadge(status: .implementedNotDeviceTested)
            Text("The server, Lifesteal rules and AI play are tested automatically on a build computer with 10 AI players. None of it has been run on a physical iPhone yet, so the 10-player and 6-recording targets are unverified on your device. Measured frame rates are shown while recording.")
                .font(.caption).foregroundStyle(ZMF.muted)
            Text("This is Minecraft Bedrock Edition's world format and network protocol (via the open-source Dragonfly server), not Java Edition. There are no mobs, no redstone and no Nether in this engine. The picture uses flat-coloured blocks because the app ships no Minecraft textures.")
                .font(.caption).foregroundStyle(ZMF.muted)
            Button("Reset Season 1…", role: .destructive) { confirmReset = true }.disabled(smp.running)
        }
    }
}

// MARK: - Creator editor

struct SMPCreatorEditor: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var smp = SMPStore.shared
    @State var creator: SMPCreator
    let isNew: Bool

    var body: some View {
        Form {
            Section("Player") {
                if isNew {
                    TextField("Minecraft name (letters, numbers, _)", text: $creator.name)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    LabeledContent("Name", value: creator.name)
                }
                TextField("Personality", text: $creator.personality, axis: .vertical).lineLimit(3...6)
            }
            Section("Traits") {
                trait("Aggression", $creator.aggression)
                trait("Loyalty", $creator.loyalty)
                trait("Bravery", $creator.bravery)
                trait("Talkative", $creator.talkative)
            }
            if !isNew {
                Section("Goal (the creator may change it)") {
                    Picker("Goal", selection: Binding(get: { creator.goal }, set: { creator.goal = $0; smp.setGoalManually(creator.name, $0) })) {
                        Text("None — free play").tag("")
                        Text("Gather resources").tag("gather")
                        Text("Hide").tag("hide")
                        ForEach(smp.rows.filter { !$0.eliminated && $0.name != creator.name }) { r in
                            Text("Hunt \(r.name)").tag("hunt:\(r.name)")
                            Text("Follow \(r.name)").tag("follow:\(r.name)")
                        }
                    }
                }
                Section("Memory (from real events)") {
                    if creator.memory.isEmpty { Text("No memories yet.").foregroundStyle(ZMF.muted) }
                    ForEach(Array(creator.memory.enumerated().reversed()), id: \.offset) { _, m in Text(m).font(.caption) }
                }
            }
        }
        .navigationTitle(isNew ? "New AI creator" : creator.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    if isNew {
                        creator.name = SMPStore.validName(creator.name)
                        if creator.name.count < 3 { smp.notice = "Names need at least 3 letters or numbers."; return }
                        creator.active = smp.state.creators.filter { $0.active }.count < EngineBridge.maxAIPlayers
                        smp.addCreator(creator)
                    } else {
                        // Keep what the brain changed while this sheet was open; save only the edited fields.
                        if var live = smp.state.creators.first(where: { $0.id == creator.id }) {
                            live.personality = creator.personality
                            live.aggression = creator.aggression; live.loyalty = creator.loyalty
                            live.bravery = creator.bravery; live.talkative = creator.talkative
                            smp.updateCreator(live)
                        }
                    }
                    dismiss()
                }
            }
        }
    }

    private func trait(_ label: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text("\(label): \(Int(value.wrappedValue * 100))%").font(.caption)
            Slider(value: value, in: 0...1)
        }
    }
}

// MARK: - Admin live stream

struct POVSceneView: UIViewRepresentable {
    let world: POVWorld
    let player: String

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = world.scene
        v.backgroundColor = .black
        v.antialiasingMode = .none
        v.preferredFramesPerSecond = 30
        v.rendersContinuously = true
        v.isPlaying = true
        v.allowsCameraControl = false
        v.pointOfView = world.camera(for: player)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let cam = world.camera(for: player)
        if v.pointOfView !== cam { v.pointOfView = cam }
    }
}

struct SMPLiveStreamView: View {
    @StateObject private var smp = SMPStore.shared

    private var name: String { smp.liveName ?? "" }
    private var creator: SMPCreator? { smp.state.creators.first { $0.name == name } }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if smp.running, !name.isEmpty {
                    POVSceneView(world: smp.world, player: name)
                    if smp.livePose == nil {
                        Text("\(name) is respawning or offline…").font(.caption.bold()).padding(8)
                            .background(.black.opacity(0.6), in: Capsule()).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    Color.black
                    Text("Start the server to watch a live point of view.").foregroundStyle(ZMF.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                hud
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipped()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(smp.rows.filter { $0.online }) { r in
                        Button { smp.liveName = r.name } label: {
                            HStack(spacing: 4) {
                                if smp.recording.contains(r.name) { Circle().fill(.red).frame(width: 7, height: 7) }
                                Text(r.name).font(.caption.bold())
                                Text("\(r.hearts)♥").font(.caption2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(r.name == name ? ZMF.red : ZMF.card2, in: Capsule())
                            .foregroundStyle(.white)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal).padding(.vertical, 8)
            }

            List {
                Section {
                    Toggle("Auto-switch to whoever just got a kill", isOn: $smp.autoDirector)
                    if !name.isEmpty, smp.running {
                        Button {
                            Task { await smp.toggleRecording(name) }
                        } label: {
                            Label(smp.recording.contains(name) ? "Stop recording \(name)" : "Record \(name)'s POV",
                                  systemImage: smp.recording.contains(name) ? "stop.circle.fill" : "record.circle")
                        }.tint(.red)
                    }
                }
                if let c = creator {
                    Section("\(c.name)'s mind") {
                        LabeledContent("Goal", value: c.goal.isEmpty ? "free play" : c.goal)
                        if !c.allies.isEmpty { LabeledContent("Allies", value: c.allies.joined(separator: ", ")) }
                        if !c.rivals.isEmpty { LabeledContent("Rivals", value: c.rivals.joined(separator: ", ")) }
                        if !c.lastThought.isEmpty { Text("“\(c.lastThought)”").font(.callout).italic() }
                        if !c.lastBrain.isEmpty { Text("Decided by: \(c.lastBrain)").font(.caption2).foregroundStyle(ZMF.muted) }
                    }
                }
                Section("Live feed") {
                    ForEach(smp.state.events.suffix(12).reversed()) { e in
                        Label(e.line, systemImage: e.symbol).font(.caption)
                    }
                }
            }
        }
        .background(ZMF.black)
        .navigationTitle("Admin live stream")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var hud: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("● LIVE").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3).background(.red, in: Capsule())
                Text("ADMIN ONLY").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule())
            }
            if let p = smp.livePose {
                Text("\(name) · \(smp.row(name)?.hearts ?? 0) ♥").font(.caption.bold())
                ProgressView(value: Swift.min(1, Swift.max(0, p.max > 0 ? p.hp / p.max : 0))).tint(.red).frame(width: 110)
                if !p.held.isEmpty { Text(p.held.replacingOccurrences(of: "_", with: " ")).font(.caption2) }
            }
        }
        .foregroundStyle(.white)
        .shadow(radius: 2)
        .padding(10)
    }
}

struct SMPTakePlayer: View {
    let url: URL
    let title: String
    @State private var player: AVPlayer?
    var body: some View {
        VideoPlayer(player: player)
            .onAppear { if player == nil { player = AVPlayer(url: url) }; player?.play() }
            .onDisappear { player?.pause() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .background(Color.black)
    }
}
