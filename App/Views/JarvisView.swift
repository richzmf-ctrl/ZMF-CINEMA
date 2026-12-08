// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// J.A.R.V.I.S. (spec §5), ZMF+ library (spec §24), ZMF Omniverse (spec §25).

import AVKit
import SwiftUI
import ZMFCore

// MARK: - J.A.R.V.I.S.

struct JarvisView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @EnvironmentObject var models: ModelManager
    @AppStorage("currentProduction") private var currentID = ""
    @State private var department: Department = .executiveProducer
    @State private var input = ""
    @State private var thinking = false

    var messages: [JarvisMessage] {
        store.jarvis.messages.filter { $0.productionID == UUID(uuidString: currentID) || $0.productionID == nil }.suffix(200)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ProductionPicker(selection: $currentID)
                Spacer()
                Picker("Department", selection: $department) { ForEach(Department.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
            }.padding(.horizontal)
            Text(models.activeLanguageModel.map { "Core: \($0.name) · on-device · \(Department.allCases.count) departments" } ?? "No language model installed — open Model Center.")
                .font(.caption2).foregroundStyle(models.activeLanguageModel == nil ? .orange : .secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { m in bubble(m).id(m.id) }
                        if thinking { HStack { ProgressView(); Text(director.activity[UUID(uuidString: currentID) ?? UUID()] ?? "Thinking on device…").font(.caption) } }
                    }.padding()
                }
                .onChange(of: store.jarvis.messages.count) { _, _ in if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } } }
            }
            suggestions
            HStack {
                TextField("Ask J.A.R.V.I.S. — “greenlight”, “make shot 3 a close-up”, “add rain”…", text: $input, axis: .vertical).lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }.disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || thinking)
                    .accessibilityLabel("Send")
            }.padding()
        }
        .studioBackground()
        .navigationTitle("J.A.R.V.I.S.")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { OfflineIndicator() } }
    }

    var suggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(["GREENLIGHT PRODUCTION", "Write the screenplay", "Plan the shots", "Summarize the cast", "Write a logline"], id: \.self) { s in
                    Button(s) { input = s; send() }.font(.caption).buttonStyle(.bordered)
                }
            }.padding(.horizontal)
        }
    }

    func bubble(_ m: JarvisMessage) -> some View {
        VStack(alignment: m.role == "user" ? .trailing : .leading, spacing: 2) {
            if m.role != "user" { Text(m.department).font(.caption2.bold()).foregroundStyle(Theme.gold) }
            Text(m.text).font(.callout).textSelection(.enabled).padding(10)
                .background(m.role == "user" ? Theme.gold.opacity(0.25) : Theme.panel, in: RoundedRectangle(cornerRadius: 12))
        }.frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
    }

    func append(_ role: String, _ text: String) {
        store.jarvis.messages.append(JarvisMessage(role: role, department: department.rawValue, text: text, productionID: UUID(uuidString: currentID)))
        if store.jarvis.messages.count > 2000 { store.jarvis.messages.removeFirst(store.jarvis.messages.count - 2000) }
        store.saveJarvis()
    }

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        append("user", text)
        thinking = true
        let dept = department
        Task {
            defer { thinking = false }
            do {
                let reply: String
                if let pid = UUID(uuidString: currentID), store.production(pid) != nil {
                    if dept == .executiveProducer {
                        reply = try await director.command(text, production: pid, shotID: nil, profile: .standard)
                    } else {
                        reply = try await departmentReply(dept, text, production: store.production(pid))
                    }
                    store.jarvis.projectNotes[pid, default: []].append("Q: \(text.prefix(120)) → \(reply.prefix(200))")
                } else {
                    reply = try await departmentReply(dept, text, production: nil)
                }
                append("assistant", reply)
            } catch { append("assistant", "⚠︎ " + error.localizedDescription) }
        }
    }

    func departmentReply(_ d: Department, _ text: String, production p: Production?) async throws -> String {
        guard let gen = director.llm else { throw DirectorError.missing("Install a language model in Model Center to talk to J.A.R.V.I.S.") }
        let ctx = p.map { "Production: \($0.title) (\($0.format.rawValue), \($0.genre)). Synopsis: \($0.synopsis)\n" } ?? ""
        return JSONExtraction.stripThinking(try await gen.generate(system: d.systemPrompt, prompt: ctx + text, maxTokens: 500, temperature: 0.7))
    }
}

// MARK: - ZMF+

struct ZMFPlusView: View {
    @EnvironmentObject var store: StudioStore
    @State private var playing: Production?

    var finished: [Production] { store.productions.filter { $0.finalCutPath != nil }.sorted { $0.updatedAt > $1.updatedAt } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("ZMF+").font(Theme.title(34)).foregroundStyle(Theme.goldGradient)
                Text("Your private on-device library. Plays offline.").font(.caption).foregroundStyle(.secondary)
                if finished.isEmpty { EmptyState(icon: "play.tv", title: "Nothing to watch yet", message: "Export a final cut and it appears here.") }
                shelf("Continue watching", finished.filter { (store.playback[$0.id]?.position ?? 0) > 5 })
                shelf("Recently added", Array(finished.prefix(10)))
                shelf("Favorites", finished.filter { store.favorites.contains($0.id) })
                shelf("Movies", finished.filter { !$0.format.isEpisodic })
                shelf("Series & episodes", finished.filter { !$0.episodes.isEmpty || $0.format.isEpisodic })
                ForEach(store.universes) { u in shelf(u.name, finished.filter { u.productions[$0.id] != nil }) }
            }.padding()
        }
        .studioBackground()
        .navigationTitle("ZMF+")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $playing) { p in PlayerScreen(production: p) }
    }

    @ViewBuilder func shelf(_ title: String, _ items: [Production]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading) {
                Text(title).font(.headline).foregroundStyle(Theme.goldLight)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(items) { p in poster(p) } }
                }
            }
        }
    }

    func poster(_ p: Production) -> some View {
        Button { playing = p } label: {
            VStack(alignment: .leading, spacing: 4) {
                PosterImage(production: p).frame(width: 140, height: 200).clipShape(RoundedRectangle(cornerRadius: 10))
                Text(p.title).font(.caption.bold()).lineLimit(1).foregroundStyle(.white)
                Text(p.format.rawValue).font(.caption2).foregroundStyle(.secondary)
                if let pos = store.playback[p.id]?.position, pos > 5 { ProgressView(value: min(1, pos / max(1, p.timeline.duration))).tint(Theme.gold) }
            }.frame(width: 140)
        }
        .contextMenu {
            Button(store.favorites.contains(p.id) ? "Remove from favorites" : "Add to favorites") {
                if store.favorites.contains(p.id) { store.favorites.remove(p.id) } else { store.favorites.insert(p.id) }
                store.saveFavorites()
            }
        }
    }
}

struct PosterImage: View {
    let production: Production
    @EnvironmentObject var store: StudioStore
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let f = production.shots.compactMap({ $0.pinnedVersion?.frameFile }).first, let u = store.url(production, f), let img = UIImage(contentsOfFile: u.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else { Theme.goldGradient.opacity(0.35) }
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
            Text(production.title.uppercased()).font(Theme.title(15)).foregroundStyle(.white).padding(8)
        }
    }
}

struct PlayerScreen: View {
    let production: Production
    @EnvironmentObject var store: StudioStore
    @Environment(\.dismiss) var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            else { Text("The exported file is missing.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            Button { close() } label: { Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white.opacity(0.8)) }.padding().accessibilityLabel("Close")
        }
        .onAppear {
            guard let f = production.finalCutPath else { return }
            let u = AppPaths.exports.appendingPathComponent(f)
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let pl = AVPlayer(url: u)
            if let pos = store.playback[production.id]?.position, pos > 5 { pl.seek(to: CMTime(seconds: pos, preferredTimescale: 600)) }
            pl.play(); player = pl
        }
        .onDisappear { savePosition() }
    }

    func savePosition() {
        guard let t = player?.currentTime().seconds, t.isFinite else { return }
        player?.pause()
        store.playback[production.id] = PlaybackState(position: t, updatedAt: Date())
        store.savePlayback()
    }

    func close() { savePosition(); dismiss() }
}

// MARK: - Omniverse

struct OmniverseView: View {
    @EnvironmentObject var store: StudioStore
    @State private var newName = ""

    var body: some View {
        List {
            Section("Create universe") {
                HStack {
                    TextField("Universe name", text: $newName)
                    Button("Add") { store.universes.append(Universe(name: newName)); store.saveUniverses(); newName = "" }.disabled(newName.isEmpty)
                }
            }
            Section("Universes") {
                ForEach($store.universes) { $u in NavigationLink(u.name) { UniverseDetailView(universe: $u) } }
                    .onDelete { store.universes.remove(atOffsets: $0); store.saveUniverses() }
            }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("ZMF Omniverse")
    }
}

struct UniverseDetailView: View {
    @Binding var universe: Universe
    @EnvironmentObject var store: StudioStore
    @State private var phase = ""
    @State private var eventTitle = ""
    @State private var eventYear = 2026
    @State private var factKey = ""
    @State private var factValue = ""
    @State private var factEvent: UUID?

    var body: some View {
        Form {
            Section("Phases") {
                ForEach(universe.phases, id: \.self) { Text($0) }
                HStack { TextField("New phase", text: $phase); Button("Add") { universe.phases.append(phase); phase = ""; save() }.disabled(phase.isEmpty) }
            }
            Section("Productions & canon status") {
                ForEach(store.productions) { p in
                    Picker(p.title, selection: Binding(get: { universe.productions[p.id] }, set: { universe.productions[p.id] = $0; save() })) {
                        Text("Not in universe").tag(CanonStatus?.none)
                        ForEach(CanonStatus.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }
                }
            }
            Section("Timeline events") {
                ForEach(universe.events.sorted { $0.year < $1.year }) { e in
                    VStack(alignment: .leading) {
                        Text("\(String(e.year)) · \(e.title)").font(.subheadline)
                        ForEach(e.facts.sorted { $0.key < $1.key }, id: \.key) { Text("\($0.key) = \($0.value)").font(.caption2.monospaced()) }
                    }
                }.onDelete { idx in let sorted = universe.events.sorted { $0.year < $1.year }; let ids = idx.map { sorted[$0].id }; universe.events.removeAll { ids.contains($0.id) }; save() }
                TextField("Event", text: $eventTitle)
                Stepper("Year \(String(eventYear))", value: $eventYear, in: -5000...5000)
                Button("Add event") { universe.events.append(UniverseEvent(year: eventYear, title: eventTitle)); eventTitle = ""; save() }.disabled(eventTitle.isEmpty)
            }
            Section("Canon facts") {
                Picker("Event", selection: $factEvent) { Text("Choose").tag(UUID?.none); ForEach(universe.events) { Text($0.title).tag(Optional($0.id)) } }
                TextField("Key (e.g. MAYA.status)", text: $factKey)
                TextField("Value (e.g. alive)", text: $factValue)
                Button("Record fact") {
                    if let id = factEvent, let i = universe.events.firstIndex(where: { $0.id == id }) { universe.events[i].facts[factKey] = factValue; factKey = ""; factValue = ""; save() }
                }.disabled(factEvent == nil || factKey.isEmpty)
            }
            Section("Continuity conflicts") {
                let c = universe.conflicts()
                if c.isEmpty { Label("No contradictions in canon", systemImage: "checkmark.seal").foregroundStyle(.green) }
                ForEach(c, id: \.self) { x in Text("⚠︎ \(x.key): “\(x.a)” (\(x.eventA)) vs “\(x.b)” (\(x.eventB))").font(.caption).foregroundStyle(.orange) }
                Text("Conflicts are flagged, never auto-rewritten.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(universe.name)
    }

    func save() { store.saveUniverses() }
}
