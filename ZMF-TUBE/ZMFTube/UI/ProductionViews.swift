import SwiftUI
import UIKit
import PhotosUI
import AVKit

extension AppStore {
    func episode(_ pid: UUID, _ eid: UUID) -> Episode? { production(pid)?.episodes.first { $0.id == eid } }
    func updateEpisode(_ pid: UUID, _ ep: Episode) {
        guard var p = production(pid), let i = p.episodes.firstIndex(where: { $0.id == ep.id }) else { return }
        p.episodes[i] = ep
        update(p)
    }
    func shot(_ pid: UUID, _ eid: UUID, _ sid: UUID) -> Shot? { episode(pid, eid)?.shots.first { $0.id == sid } }
    func updateShot(_ pid: UUID, _ eid: UUID, _ s: Shot) {
        guard var ep = episode(pid, eid), let i = ep.shots.firstIndex(where: { $0.id == s.id }) else { return }
        ep.shots[i] = s
        updateEpisode(pid, ep)
    }
    func castDescription(_ p: Production) -> String {
        p.castSlots.map { slot in
            let ch = character(slot.characterID)?.name ?? slot.roleName
            let ac = actor(slot.actorID ?? character(slot.characterID)?.actorID)?.fullName ?? "uncast"
            return "\(ch) (\(ac))"
        }.joined(separator: ", ")
    }
}

struct ProductionsListView: View {
    @EnvironmentObject var store: AppStore
    @State private var newTitle = ""
    var body: some View {
        List {
            Section("New original production") {
                HStack {
                    TextField("Title", text: $newTitle)
                    Button("Create") {
                        var p = Production(title: newTitle)
                        p.channelID = store.ownerChannel?.id
                        p.episodes = [Episode(title: "Episode 1")]
                        p.aspect = store.db.settings.defaultAspect
                        store.db.productions.append(p)
                        newTitle = ""
                    }.disabled(newTitle.isEmpty)
                }
            }
            ForEach(ProductionKind.allCases, id: \.self) { kind in
                let items = store.db.productions.filter { $0.kind == kind }
                if !items.isEmpty {
                    Section(kind.rawValue) {
                        ForEach(items) { p in
                            NavigationLink { ProductionDetailView(productionID: p.id) } label: {
                                VStack(alignment: .leading) {
                                    Text(p.title).bold()
                                    Text("\(p.episodes.count) episodes · \(p.style.rawValue)").font(.caption).foregroundStyle(ZMF.muted)
                                }
                            }
                        }
                        .onDelete { idx in
                            let ids = idx.map { items[$0].id }
                            store.db.productions.removeAll { ids.contains($0.id) && $0.kind != .myStreet }
                        }
                    }
                }
            }
        }
        .navigationTitle("Productions")
    }
}

struct ProductionDetailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    let productionID: UUID
    @State private var preflight: String?
    @State private var screenplayURL: URL?

    var binding: Binding<Production> {
        Binding(get: { store.production(productionID) ?? Production(title: "Deleted") }, set: { store.update($0) })
    }

    var body: some View {
        let p = binding.wrappedValue
        Form {
            Section {
                TextField("Title", text: binding.title).font(.headline)
                if p.kind == .myStreet {
                    Text("Fan-inspired live-action production. Public distribution of a direct adaptation requires the rights holder's permission.").font(.caption).foregroundStyle(ZMF.muted)
                }
                Toggle("I hold adaptation rights for the source material", isOn: binding.rightsConfirmed)
                Picker("Mode", selection: binding.mode) {
                    ForEach(AdaptationMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                }
                if p.mode == .faithful && !p.rightsConfirmed {
                    Text("Faithful Adaptation is blocked until you confirm adaptation rights. Original Expanded Universe creates distinct original stories instead.").font(.caption).foregroundStyle(.orange)
                }
                Picker("Style", selection: binding.style) { ForEach(ProductionStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Automation", selection: binding.automation) { ForEach(AutomationLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Aspect", selection: binding.aspect) { ForEach(AspectChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Release channel", selection: binding.channelID) {
                    ForEach(store.db.channels) { c in Text(c.name).tag(Optional(c.id)) }
                }
                LabeledField(label: "Series bible", text: binding.bible, axis: .vertical)
            } header: { Text(p.kind.rawValue) }

            castSection(p)

            Section("Episodes") {
                ForEach(p.episodes.sorted { ($0.season, $0.number) < ($1.season, $1.number) }) { e in
                    NavigationLink { EpisodeView(productionID: p.id, episodeID: e.id) } label: {
                        VStack(alignment: .leading) {
                            Text("S\(e.season)E\(e.number) · \(e.title)").bold()
                            Text("\(e.scriptSections.count) script sections · \(e.shots.count) shots · \(e.shots.filter { $0.clipFileName != nil }.count) with footage\(e.exportedVideoID != nil ? " · exported" : "")")
                                .font(.caption).foregroundStyle(ZMF.muted)
                        }
                    }
                }
                .onDelete { idx in
                    let sorted = p.episodes.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
                    let ids = idx.map { sorted[$0].id }
                    var x = binding.wrappedValue; x.episodes.removeAll { ids.contains($0.id) }; binding.wrappedValue = x
                }
                Button("Add episode") {
                    var x = binding.wrappedValue
                    let season = x.episodes.map { $0.season }.max() ?? 1
                    let n = (x.episodes.filter { $0.season == season }.map { $0.number }.max() ?? 0) + 1
                    x.episodes.append(Episode(season: season, number: n, title: "Episode \(n)"))
                    binding.wrappedValue = x
                }
                Button("Export full screenplay (.txt)") { screenplayURL = exportScreenplay(p) }
                    .disabled(p.episodes.allSatisfy { $0.scriptSections.isEmpty })
                Button("Start next season") {
                    var x = binding.wrappedValue
                    let season = (x.episodes.map { $0.season }.max() ?? 0) + 1
                    x.episodes.append(Episode(season: season, number: 1, title: "Season \(season) premiere"))
                    binding.wrappedValue = x
                }
            }

            Section {
                Button { startProduction() } label: { Label("Start Production", systemImage: "play.circle.fill").font(.headline) }
                if let preflight { Text(preflight).font(.caption) }
            } footer: {
                Text("Start Production voices every dialogue line and assembles every episode that has footage. Shots without filmed, imported or generated footage are reported — never replaced with photos or slideshows.")
            }
        }
        .navigationTitle(p.kind == .myStreet ? "MyStreet Studio" : "Production")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { screenplayURL.map { IdentURL(url: $0) } }, set: { screenplayURL = $0?.url })) { ShareSheet(items: [$0.url]) }
    }

    func exportScreenplay(_ p: Production) -> URL? {
        let safe = p.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let base = safe.isEmpty ? "screenplay" : String(safe.prefix(40))
        let url = AppPaths.exports.appendingPathComponent(base + "-screenplay.txt")
        do {
            try BookAdapter.screenplayText(production: p, episodes: p.episodes).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }

    @ViewBuilder func castSection(_ p: Production) -> some View {
        Section {
            ForEach(p.castSlots) { slot in
                CastSlotRow(productionID: p.id, slotID: slot.id)
            }
            .onDelete { idx in var x = binding.wrappedValue; x.castSlots.remove(atOffsets: idx); binding.wrappedValue = x }
            Button("Add role") {
                var x = binding.wrappedValue; x.castSlots.append(CastSlot(roleName: "New role")); binding.wrappedValue = x
            }
            Button { autoCast() } label: { Label("Auto-cast unlocked roles", systemImage: "wand.and.stars") }
            NavigationLink { SeriesCastView(productionID: p.id) } label: { Label("Series cast memory — who plays who", systemImage: "person.2.badge.key") }
        } header: { Text("Casting") } footer: {
            Text("Rename any role (for example to a WorldFamilyTree name). Assign a custom character and an approved actor. This cast is shared by every episode of the series, and locked roles are never changed by auto-casting.")
        }
    }

    /// Deterministic auto-casting: keep locks, reuse a character's actor, otherwise pick the best-prepared unused eligible actor.
    func autoCast() {
        var x = binding.wrappedValue
        var used = Set(x.castSlots.compactMap { $0.actorID })
        let eligible = store.actors.filter { $0.castingEligible }.sorted { score($0) > score($1) }
        for i in x.castSlots.indices where !x.castSlots[i].locked {
            if x.castSlots[i].characterID == nil {
                var c = FictionalCharacter(name: x.castSlots[i].roleName)
                c.source = x.kind == .myStreet ? .myStreetSlot : .originalUniverse
                store.characters.append(c)
                x.castSlots[i].characterID = c.id
            }
            if x.castSlots[i].actorID == nil {
                if let ca = store.character(x.castSlots[i].characterID)?.actorID, store.actor(ca)?.castingEligible == true {
                    x.castSlots[i].actorID = ca
                } else if let pick = eligible.first(where: { !used.contains($0.id) }) {
                    x.castSlots[i].actorID = pick.id
                }
            }
            if let aid = x.castSlots[i].actorID {
                used.insert(aid)
                if var a = store.actor(aid), !a.productionHistory.contains(x.title) { a.productionHistory.append(x.title); store.update(a) }
                if var c = store.character(x.castSlots[i].characterID), c.actorID == nil || !c.actorLocked { c.actorID = aid; store.update(c) }
            }
        }
        let old = binding.wrappedValue
        binding.wrappedValue = x
        store.recordCastChanges(old: old, new: x)
    }

    func score(_ a: DigitalActor) -> Int {
        (a.references.contains { $0.approved } ? 2 : 0) + (a.voice.kind != .none ? 1 : 0) + (a.performance.references.contains { $0.descriptors != nil } ? 1 : 0)
    }

    func startProduction() {
        let p = binding.wrappedValue
        if p.mode == .faithful && !p.rightsConfirmed { preflight = "Blocked: confirm adaptation rights or switch to Original Expanded Universe."; return }
        var notes: [String] = []
        var queued = 0
        for e in p.episodes {
            let lines = e.shots.flatMap { $0.dialogue }
            let unvoiced = lines.filter { $0.audioFileName == nil }.count
            let withFootage = e.shots.filter { $0.clipFileName != nil }.count
            let missing = e.shots.count - withFootage
            if e.shots.isEmpty { notes.append("S\(e.season)E\(e.number): no shots yet — write a script and build a shot list."); continue }
            if unvoiced > 0 { runner.enqueue(.renderDialogue, title: "\(p.title) S\(e.season)E\(e.number) dialogue", target: p.id, secondary: e.id, priority: 2); queued += 1 }
            if withFootage > 0 { runner.enqueue(.assembleEpisode, title: "\(p.title) S\(e.season)E\(e.number) assembly", target: p.id, secondary: e.id, priority: 1); queued += 1 }
            if missing > 0 { notes.append("S\(e.season)E\(e.number): \(missing) of \(e.shots.count) shots need footage. Neural video generation is unavailable in v0.1.1 — film or import footage for those shots.") }
        }
        preflight = "Queued \(queued) jobs in CHRONOS.\n" + notes.joined(separator: "\n")
    }
}

struct CastSlotRow: View {
    @EnvironmentObject var store: AppStore
    let productionID: UUID
    let slotID: UUID

    var slot: Binding<CastSlot> {
        Binding(get: { store.production(productionID)?.castSlots.first { $0.id == slotID } ?? CastSlot(roleName: "") },
                set: { new in
                    guard var p = store.production(productionID), let i = p.castSlots.firstIndex(where: { $0.id == slotID }) else { return }
                    let old = p
                    p.castSlots[i] = new
                    store.update(p)
                    store.recordCastChanges(old: old, new: p)
                })
    }

    var body: some View {
        let s = slot.wrappedValue
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Role", text: slot.roleName).font(.subheadline.bold())
                Toggle(isOn: slot.locked) { Image(systemName: s.locked ? "lock.fill" : "lock.open") }.toggleStyle(.button)
            }
            Picker("Character", selection: slot.characterID) {
                Text("None").tag(UUID?.none)
                ForEach(store.characters) { c in Text(c.name).tag(Optional(c.id)) }
            }.font(.caption).disabled(s.locked)
            Picker("Actor", selection: slot.actorID) {
                Text("Uncast").tag(UUID?.none)
                ForEach(store.actors.filter { $0.castingEligible || $0.id == s.actorID }) { a in Text(a.fullName).tag(Optional(a.id)) }
            }.font(.caption).disabled(s.locked)
        }
    }
}

// MARK: - Episode

struct EpisodeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    let productionID: UUID
    let episodeID: UUID
    @State private var writing = false
    @State private var writeError: String?
    @State private var editSection: Int?
    @State private var manualText = ""
    @State private var confirmRebuild = false

    var binding: Binding<Episode> {
        Binding(get: { store.episode(productionID, episodeID) ?? Episode(title: "Deleted") },
                set: { store.updateEpisode(productionID, $0) })
    }
    var production: Production? { store.production(productionID) }
    var plannedSections: Int { max(1, Int((binding.wrappedValue.targetRuntimeMinutes * 60 / 90).rounded(.up))) }

    var body: some View {
        let e = binding.wrappedValue
        Form {
            Section("Episode") {
                TextField("Title", text: binding.title)
                Stepper("Season \(e.season)", value: binding.season, in: 1...99)
                Stepper("Episode \(e.number)", value: binding.number, in: 1...999)
                LabeledField(label: "Logline", text: binding.logline, axis: .vertical)
                Picker("Target runtime", selection: binding.targetRuntimeMinutes) {
                    ForEach([0.5, 1, 5, 10, 15, 22, 30, 45, 90], id: \.self) { m in Text(m < 1 ? "30 seconds" : "\(Int(m)) minutes").tag(m) }
                }
            }
            Section {
                Text("\(e.scriptSections.count) of \(plannedSections) sections written").font(.caption)
                ForEach(e.scriptSections.indices, id: \.self) { i in
                    Button { editSection = i } label: {
                        VStack(alignment: .leading) {
                            Text("Section \(i + 1)").font(.caption.bold())
                            Text(e.scriptSections[i]).font(.caption2).lineLimit(4).foregroundStyle(ZMF.muted)
                        }
                    }.buttonStyle(.plain)
                }
                .onDelete { idx in var x = binding.wrappedValue; x.scriptSections.remove(atOffsets: idx); binding.wrappedValue = x }
                Button {
                    writeNext()
                } label: {
                    HStack { if writing { ProgressView() }; Text(e.scriptSections.count >= plannedSections ? "Write an extra section with JARVIS" : "Write section \(e.scriptSections.count + 1) with JARVIS") }
                }.disabled(writing || !Jarvis.isAvailable)
                if !Jarvis.isAvailable { Text("JARVIS: \(Jarvis.availabilityDescription). You can still write or paste a script below.").font(.caption2).foregroundStyle(.orange) }
                if let writeError { Text(writeError).font(.caption2).foregroundStyle(.red) }
                TextField("Paste or type screenplay text", text: $manualText, axis: .vertical).lineLimit(3...10).font(.caption)
                Button("Add as section") {
                    var x = binding.wrappedValue; x.scriptSections.append(manualText); binding.wrappedValue = x; manualText = ""
                }.disabled(manualText.isEmpty)
                if !e.continuitySummary.isEmpty {
                    Text("Continuity: \(e.continuitySummary)").font(.caption2).foregroundStyle(ZMF.muted)
                }
            } header: { Text("Script Studio") } footer: {
                Text("Long episodes are written section by section with a running continuity summary, so the on-device model's small context window never truncates the story. Rendering feasibility is reported separately below.")
            }
            Section {
                Button("Build shot list from script") { if e.shots.isEmpty { rebuildShots() } else { confirmRebuild = true } }
                    .disabled(e.scriptSections.isEmpty)
                ForEach(e.shots) { s in
                    NavigationLink { ShotEditorView(productionID: productionID, episodeID: episodeID, shotID: s.id) } label: { ShotRow(shot: s) }
                }
                .onMove { from, to in var x = binding.wrappedValue; x.shots.move(fromOffsets: from, toOffset: to); binding.wrappedValue = x }
                .onDelete { idx in var x = binding.wrappedValue; x.shots.remove(atOffsets: idx); binding.wrappedValue = x }
                Button("Add shot") { var x = binding.wrappedValue; x.shots.append(Shot(heading: "NEW SHOT")); binding.wrappedValue = x }
            } header: { Text("Shot Studio (\(e.shots.count) shots)") }
            Section("Rendering feasibility") {
                let withFootage = e.shots.filter { $0.clipFileName != nil }.count
                let lines = e.shots.flatMap { $0.dialogue }
                LabeledContent("Shots with footage", value: "\(withFootage) / \(e.shots.count)")
                LabeledContent("Dialogue lines voiced", value: "\(lines.filter { $0.audioFileName != nil }.count) / \(lines.count)")
                LabeledContent("Neural video generation", value: "Unavailable (no compatible model)")
                Button("Voice all dialogue") { runner.enqueue(.renderDialogue, title: "S\(e.season)E\(e.number) dialogue", target: productionID, secondary: episodeID, priority: 2) }
                    .disabled(lines.isEmpty)
                Button("Assemble & export MP4") { runner.enqueue(.assembleEpisode, title: "S\(e.season)E\(e.number) assembly", target: productionID, secondary: episodeID) }
                    .disabled(withFootage == 0)
                if let v = store.video(e.exportedVideoID) {
                    NavigationLink { PlayerView(videoID: v.id) } label: { Label("Watch exported episode", systemImage: "play.rectangle.fill") }
                    Text(e.lastExportNote).font(.caption2).foregroundStyle(ZMF.muted)
                }
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("S\(e.season)E\(e.number)")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { editSection.map { IdentInt(value: $0) } }, set: { editSection = $0?.value })) { item in
            SectionEditor(text: Binding(get: { binding.wrappedValue.scriptSections.indices.contains(item.value) ? binding.wrappedValue.scriptSections[item.value] : "" },
                                        set: { v in var x = binding.wrappedValue; if x.scriptSections.indices.contains(item.value) { x.scriptSections[item.value] = v }; binding.wrappedValue = x }))
        }
        .confirmationDialog("Replace the existing shot list?", isPresented: $confirmRebuild) {
            Button("Replace shots", role: .destructive) { rebuildShots() }
        }
    }

    func writeNext() {
        guard let p = production else { return }
        writing = true; writeError = nil
        let e = binding.wrappedValue
        let total = max(plannedSections, e.scriptSections.count + 1)
        Task {
            do {
                let k = e.scriptSections.count
                let beat = e.outline.flatMap { $0.indices.contains(k) ? $0[k] : nil }
                let r = try await Jarvis.writeScriptSection(production: p, episode: e, sectionIndex: k,
                                                            totalSections: total, cast: store.castDescription(p), beat: beat)
                var x = binding.wrappedValue
                x.scriptSections.append(r.section)
                x.continuitySummary = r.summary
                binding.wrappedValue = x
            } catch { writeError = error.localizedDescription }
            writing = false
        }
    }

    func rebuildShots() {
        let chars = store.characters
        var x = binding.wrappedValue
        x.shots = Jarvis.shots(fromScript: x.script, characters: chars)
        binding.wrappedValue = x
    }
}

struct IdentInt: Identifiable { let value: Int; var id: Int { value } }

struct SectionEditor: View {
    @Binding var text: String
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            TextEditor(text: $text).font(.system(.footnote, design: .monospaced)).padding(.horizontal)
                .navigationTitle("Edit section")
                .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct ShotRow: View {
    @EnvironmentObject var store: AppStore
    let shot: Shot
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(ZMF.card2)
                Image(systemName: shot.clipFileName == nil ? "video.slash" : "video.fill").foregroundStyle(shot.clipFileName == nil ? Color.orange : Color.green)
            }.frame(width: 44, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(shot.heading).font(.caption.bold()).lineLimit(1)
                Text(shot.dialogue.first.map { "\($0.speaker): \($0.text)" } ?? shot.description).font(.caption2).lineLimit(2).foregroundStyle(ZMF.muted)
                Text("\(shot.status.rawValue) · \(shot.clipOrigin.rawValue)").font(.caption2).foregroundStyle(.mint)
            }
        }
    }
}

// MARK: - Shot editor

struct ShotEditorView: View {
    @EnvironmentObject var store: AppStore
    let productionID: UUID
    let episodeID: UUID
    let shotID: UUID
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showLibraryPick = false
    @State private var clipDuration: Double = 0

    var binding: Binding<Shot> {
        Binding(get: { store.shot(productionID, episodeID, shotID) ?? Shot() }, set: { store.updateShot(productionID, episodeID, $0) })
    }
    var castCharacters: [FictionalCharacter] {
        let ids = store.production(productionID)?.castSlots.compactMap { $0.characterID } ?? []
        let cast = ids.compactMap { store.character($0) }
        return cast.isEmpty ? store.characters : cast
    }

    var body: some View {
        let s = binding.wrappedValue
        Form {
            Section("Shot") {
                LabeledField(label: "Heading", text: binding.heading)
                LabeledField(label: "Action / description", text: binding.description, axis: .vertical)
                LabeledField(label: "Camera (angle, movement, lens)", text: binding.camera)
                Picker("Location", selection: binding.locationID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.db.locations) { l in Text(l.name).tag(Optional(l.id)) }
                }
                Stepper(String(format: "Target %.0f s", s.targetDuration), value: binding.targetDuration, in: 1...30)
                Picker("Status", selection: binding.status) { ForEach(ShotStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            Section("Characters in shot") {
                ForEach(castCharacters) { c in
                    Toggle(c.name, isOn: Binding(get: { s.characterIDs.contains(c.id) }, set: { on in
                        var x = binding.wrappedValue
                        if on { if !x.characterIDs.contains(c.id) { x.characterIDs.append(c.id) } } else { x.characterIDs.removeAll { $0 == c.id } }
                        binding.wrappedValue = x
                    }))
                }
            }
            Section("Dialogue") {
                ForEach(binding.dialogue) { $line in
                    VStack(alignment: .leading) {
                        Picker("Speaker", selection: $line.characterID) {
                            Text(line.speaker.isEmpty ? "Unassigned" : line.speaker).tag(UUID?.none)
                            ForEach(castCharacters) { c in Text(c.name).tag(Optional(c.id)) }
                        }.font(.caption)
                        TextField("Line", text: $line.text, axis: .vertical).font(.footnote)
                        if let a = line.audioFileName {
                            Button { VoiceEngine.shared.play(AppPaths.audio.appendingPathComponent(a)) } label: {
                                Label(String(format: "Voiced (%.1f s) — Apple speech synthesis", line.audioDuration), systemImage: "speaker.wave.2")
                            }.font(.caption2).buttonStyle(.borderless)
                        }
                    }
                    .onChange(of: line.text) { _, _ in line.audioFileName = nil }
                    .onChange(of: line.characterID) { _, id in line.speaker = store.character(id)?.name ?? line.speaker; line.audioFileName = nil }
                }
                .onDelete { idx in var x = binding.wrappedValue; x.dialogue.remove(atOffsets: idx); binding.wrappedValue = x }
                Button("Add line") { var x = binding.wrappedValue; x.dialogue.append(DialogueLine(speaker: "", text: "")); binding.wrappedValue = x }
            }
            Section {
                if let f = s.clipFileName {
                    let url = AppPaths.media.appendingPathComponent(f)
                    VideoPlayer(player: AVPlayer(url: url)).frame(height: 200)
                    Text("Footage: \(s.clipOrigin.rawValue)").font(.caption)
                    if clipDuration > 0 {
                        VStack {
                            HStack { Text(String(format: "In %.1f s", s.trimStart)).font(.caption2); Slider(value: binding.trimStart, in: 0...max(0.1, clipDuration)) }
                            HStack { Text(String(format: "Out %.1f s", s.trimEnd > 0 ? s.trimEnd : clipDuration)).font(.caption2)
                                Slider(value: Binding(get: { s.trimEnd > 0 ? s.trimEnd : clipDuration }, set: { binding.wrappedValue.trimEnd = $0 }), in: 0...max(0.1, clipDuration)) }
                        }
                    }
                    Button("Remove footage", role: .destructive) { var x = binding.wrappedValue; x.clipFileName = nil; x.clipOrigin = .none; x.trimStart = 0; x.trimEnd = 0; binding.wrappedValue = x }
                }
                PhotosPicker(selection: $pickerItem, matching: .videos) { Label("Import footage from Photos", systemImage: "photo.on.rectangle") }
                Button { showCamera = true } label: { Label("Film this shot", systemImage: "video.fill") }
                Button { showLibraryPick = true } label: { Label("Use a video from my library", systemImage: "play.square.stack") }
            } header: { Text("Footage") } footer: {
                Text("Clips are labeled filmed, imported, generated or composited in the final production.")
            }
            Section("Reality Remake reconstruction plan") {
                if !s.reconstructionPlan.isEmpty { Text(s.reconstructionPlan).font(.caption) }
                JarvisButton(title: "Plan live-action reconstruction") {
                    let cast = s.characterIDs.compactMap { store.character($0) }.map { c in
                        "\(c.name): \(c.appearance) wearing \(c.wardrobe); played by \(store.actor(c.actorID)?.fullName ?? "uncast")"
                    }.joined(separator: "; ")
                    let loc = store.location(s.locationID).map { "\($0.name): \($0.architecture) \($0.lighting)" } ?? "unspecified"
                    let prompt = "Write a concise live-action shot plan for: \(s.heading). Action: \(s.description). Cast: \(cast). Location: \(loc). Dialogue: \(s.dialogue.map { "\($0.speaker): \($0.text)" }.joined(separator: " / ")). Give: scene description, performance instructions, costume, lighting, camera angle, camera movement, dialogue timing. Under 150 words."
                    let r = try await Jarvis.ask(prompt, department: .director)
                    var x = binding.wrappedValue; x.reconstructionPlan = r; binding.wrappedValue = x
                }
            }
            Section("Neural generation") {
                UnavailableNote(title: "Generate this shot with AI — unavailable",
                                detail: "No video diffusion model with a verified iPhone runtime is integrated in v0.1.1 (see Model Manager). This button stays disabled rather than producing a fake clip.")
            }
        }
        .navigationTitle("Shot")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: s.clipFileName) {
            if let f = s.clipFileName { clipDuration = await MediaImporter.inspect(AppPaths.media.appendingPathComponent(f)).duration } else { clipDuration = 0 }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let movie = try? await item.loadTransferable(type: MovieFile.self) { attach(movie.url, origin: .imported) }
                pickerItem = nil
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraRecorder { url in showCamera = false; if let url { attach(url, origin: .filmed) } }.ignoresSafeArea()
        }
        .sheet(isPresented: $showLibraryPick) {
            NavigationStack {
                List(store.db.videos.filter { $0.fileName != nil && $0.playbackSupported }) { v in
                    Button {
                        var x = binding.wrappedValue
                        if let f = v.fileName, let name = try? MediaImporter.copyIn(AppPaths.media.appendingPathComponent(f), to: AppPaths.media) {
                            x.clipFileName = name
                            x.clipOrigin = v.origin == .filmed ? .filmed : (v.origin == .generated ? .generated : .imported)
                            x.status = .ready
                        }
                        binding.wrappedValue = x
                        showLibraryPick = false
                    } label: { Text(v.title) }
                }.navigationTitle("Choose footage")
            }
        }
    }

    func attach(_ url: URL, origin: ClipOrigin) {
        guard let name = try? MediaImporter.copyIn(url, to: AppPaths.media, move: true) else { return }
        var x = binding.wrappedValue
        x.clipFileName = name
        x.clipOrigin = origin
        x.trimStart = 0; x.trimEnd = 0
        x.status = .ready
        binding.wrappedValue = x
    }
}
