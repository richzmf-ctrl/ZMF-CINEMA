import SwiftUI
import UIKit
import AVFoundation

struct RealityRemakeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    @State private var showImport = false

    var sources: [VideoItem] { store.db.videos.filter { $0.fileName != nil && $0.playbackSupported } }

    var body: some View {
        List {
            Section {
                Text("JARVIS watches an authorized source video locally: shot boundaries, faces, body poses, scene classification, lighting and on-device dialogue transcription. The result is a timestamped scene manifest with reconstruction instructions for each shot.")
                    .font(.caption).foregroundStyle(ZMF.muted)
                Button { showImport = true } label: { Label("Import authorized source video", systemImage: "square.and.arrow.down") }
            }
            Section("Source videos") {
                if sources.isEmpty { Text("Import a video first.").foregroundStyle(ZMF.muted) }
                ForEach(sources) { v in
                    let job = store.db.jobs.last { $0.kind == .analyzeVideo && $0.targetID == v.id }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            FileImage(url: AppPaths.thumb(v.thumbnailFileName)).frame(width: 80, height: 45).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading) {
                                Text(v.title).font(.footnote.bold()).lineLimit(1)
                                Text("\(v.duration.timecode) · rights: \(v.provenance.rights.rawValue)").font(.caption2).foregroundStyle(ZMF.muted)
                            }
                        }
                        if let job, job.state == .running || job.state == .queued || job.state == .waiting {
                            ProgressView(value: job.progress) { Text(job.message).font(.caption2) }
                        } else if store.manifest(for: v.id) != nil {
                            NavigationLink { ManifestView(videoID: v.id) } label: { Label("Open scene manifest", systemImage: "list.bullet.rectangle") }
                        }
                        if let job, job.state == .failed { Text(job.message).font(.caption2).foregroundStyle(.red) }
                        Button(store.manifest(for: v.id) == nil ? "Analyze" : "Re-analyze") {
                            runner.enqueue(.analyzeVideo, title: "Analyze \(v.title)", target: v.id, priority: 2)
                        }.font(.caption)
                    }
                }
            }
        }
        .navigationTitle("Reality Remake Engine")
        .sheet(isPresented: $showImport) { ImportVideoView() }
    }
}

struct ManifestView: View {
    @EnvironmentObject var store: AppStore
    let videoID: UUID
    @State private var exportURL: URL?
    @State private var suggesting = false
    @State private var suggestNote: String?
    @AppStorage("castMatchThreshold") private var threshold: Double = CastRecognizer.defaultThreshold

    var body: some View {
        if let m = store.manifest(for: videoID) {
            List {
                Section("Summary") {
                    LabeledContent("Shots", value: "\(m.shots.count)")
                    LabeledContent("Scenes", value: "\(Set(m.shots.map { $0.sceneIndex }).count)")
                    LabeledContent("Flagged for review", value: "\(m.shots.filter { $0.needsReview }.count)")
                    Text(m.transcriptionNote).font(.caption)
                    Button("Export manifest JSON") { exportURL = exportJSON(m) }
                }
                Section {
                    Picker("Series", selection: seriesBinding(m)) {
                        Text("Choose…").tag(UUID?.none)
                        ForEach(store.db.productions) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if let pid = m.productionID {
                        castMemoryControls(m, pid)
                    } else {
                        Text("Choose the series this video belongs to. Its cast list is used to tag characters, and the tags are remembered for every later episode.").font(.caption).foregroundStyle(ZMF.muted)
                    }
                } header: { Text("Series cast memory") } footer: {
                    Text("Tag a character once by drawing a box around them on a shot. Cast memory compares the look of that region (shape and colours), so it also works for Minecraft-style game characters that face detection cannot see. Matches are suggestions until you confirm them.")
                }
                Section {
                    Button("Create episode from this manifest") { createEpisode(m) }.disabled(m.productionID == nil)
                } footer: {
                    Text("Confirmed characters are carried into each shot. Source dialogue is copied only when the series has adaptation rights.")
                }
                ForEach(m.shots) { s in
                    ManifestShotRow(manifestID: m.id, shot: s, productionID: m.productionID)
                }
            }
            .navigationTitle("Scene manifest")
            .sheet(item: Binding(get: { exportURL.map { IdentURL(url: $0) } }, set: { exportURL = $0?.url })) { ShareSheet(items: [$0.url]) }
        } else {
            Text("No manifest.")
        }
    }

    func seriesBinding(_ m: SceneManifest) -> Binding<UUID?> {
        Binding(get: { store.manifest(for: videoID)?.productionID },
                set: { new in
                    if let i = store.db.manifests.firstIndex(where: { $0.id == m.id }) { store.db.manifests[i].productionID = new }
                })
    }

    @ViewBuilder func castMemoryControls(_ m: SceneManifest, _ pid: UUID) -> some View {
        let learned = store.castMemory.filter { $0.productionID == pid && !$0.samples.isEmpty }.count
        let allTags = m.shots.flatMap { $0.roleTags ?? [] }
        let pending = allTags.filter { !$0.confirmed }.count
        LabeledContent("Roles with a remembered look", value: "\(learned)")
        LabeledContent("Confirmed tags / suggestions", value: "\(allTags.count - pending) / \(pending)")
        VStack(alignment: .leading) {
            Text("Match strictness \(Int(threshold * 100))%").font(.caption)
            Slider(value: $threshold, in: 0.5...0.95)
        }
        Button {
            suggestAll(m, pid)
        } label: {
            HStack { if suggesting { ProgressView() }; Text(suggesting ? "Looking for the cast…" : "Find remembered cast in every shot") }
        }.disabled(suggesting || learned == 0)
        if pending > 0 {
            Button("Confirm all \(pending) suggestions") { confirmAll(m) }
        }
        if let suggestNote { Text(suggestNote).font(.caption2).foregroundStyle(ZMF.muted) }
        NavigationLink { SeriesCastView(productionID: pid) } label: { Label("Who plays who in this series", systemImage: "person.2.badge.key") }
    }

    func suggestAll(_ m: SceneManifest, _ pid: UUID) {
        let memory = store.castMemory.filter { $0.productionID == pid && !$0.samples.isEmpty }
        guard !memory.isEmpty else { return }
        let items: [(UUID, URL?)] = m.shots.map { ($0.id, AppPaths.thumb($0.keyframeFileName)) }
        let limit = threshold
        let manifestID = m.id
        suggesting = true
        suggestNote = nil
        Task {
            var batch: [(shotID: UUID, found: [RoleSuggestion])] = []
            var matched = 0
            for (n, item) in items.enumerated() {
                guard let url = item.1 else { continue }
                let found: [RoleSuggestion] = await Task.detached(priority: .userInitiated) { () -> [RoleSuggestion] in
                    guard let cg = UIImage(contentsOfFile: url.path)?.cgImage else { return [] }
                    return CastRecognizer.suggest(regions: CastRecognizer.regionFeatures(cg), memory: memory, threshold: limit)
                }.value
                matched += found.count
                batch.append((item.0, found))
                if batch.count >= 12 {
                    store.applySuggestions(manifestID, productionID: pid, batch)
                    batch = []
                    suggestNote = "Checked \(n + 1) of \(items.count) shots…"
                }
            }
            store.applySuggestions(manifestID, productionID: pid, batch)
            suggestNote = "Checked \(items.count) shots: \(matched) possible matches. Open a shot to confirm or reject them."
            suggesting = false
        }
    }

    func confirmAll(_ m: SceneManifest) {
        guard let mi = store.db.manifests.firstIndex(where: { $0.id == m.id }) else { return }
        var x = store.db.manifests[mi]
        for si in x.shots.indices {
            guard var tags = x.shots[si].roleTags else { continue }
            for ti in tags.indices { tags[ti].confirmed = true }
            x.shots[si].roleTags = tags
        }
        store.db.manifests[mi] = x
    }

    func exportJSON(_ m: SceneManifest) -> URL? {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        let url = AppPaths.exports.appendingPathComponent("manifest-\(m.id.uuidString.prefix(8)).json")
        do { try enc.encode(m).write(to: url); return url } catch { return nil }
    }

    /// Turns detected shots into a planned episode. Dialogue is kept only when the production has adaptation rights.
    func createEpisode(_ m: SceneManifest) {
        guard let pid = m.productionID, let src = store.video(videoID) else { return }
        // Every confirmed role needs a character record so shots and voices can follow the series cast.
        let slotIDs = Set(m.shots.flatMap { $0.roleTags ?? [] }.filter { $0.confirmed && $0.productionID == pid }.map { $0.slotID })
        for sid in slotIDs { store.ensureCharacter(productionID: pid, slotID: sid) }
        guard var p = store.production(pid) else { return }
        let keepDialogue = p.rightsConfirmed && src.provenance.rights != .referenceOnly
        let season = p.episodes.map { $0.season }.max() ?? 1
        let n = (p.episodes.filter { $0.season == season }.map { $0.number }.max() ?? 0) + 1
        var e = Episode(season: season, number: n, title: "From \(src.title)")
        e.shots = m.shots.map { ms in
            var s = Shot(heading: "SCENE \(ms.sceneIndex + 1) / SHOT \(ms.shotIndex + 1)")
            let tags = (ms.roleTags ?? []).filter { $0.confirmed && $0.productionID == pid }
            let slots = tags.compactMap { t in p.castSlots.first { $0.id == t.slotID } }
            s.characterIDs = slots.compactMap { $0.characterID }
            let who = slots.map { $0.roleName }.joined(separator: ", ")
            s.description = "Source \(ms.start.timecode)–\(ms.end.timecode). \(ms.labels.joined(separator: ", ")). " + (who.isEmpty ? "\(ms.faceCount) faces, \(ms.bodyCount) bodies." : "In shot: \(who).")
            s.camera = ms.cameraNote
            s.targetDuration = max(1, ms.end - ms.start)
            s.reconstructionPlan = ms.reconstruction
            if keepDialogue && !ms.dialogue.isEmpty {
                var line = DialogueLine(speaker: "", text: ms.dialogue)
                // With exactly one tagged character in the shot, assume they are the speaker (editable in Shot Studio).
                if slots.count == 1, let cid = slots[0].characterID {
                    line.characterID = cid
                    line.speaker = store.character(cid)?.name ?? slots[0].roleName
                }
                s.dialogue = [line]
            }
            s.status = .needsFootage
            return s
        }
        p.episodes.append(e)
        p.sourceVideoID = videoID
        store.update(p)
        suggestNote = "Created S\(season)E\(n) in \(p.title) with \(e.shots.count) shots."
    }
}

struct ManifestShotRow: View {
    @EnvironmentObject var store: AppStore
    let manifestID: UUID
    let shot: ManifestShot
    var productionID: UUID? = nil
    @State private var showTagger = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                FileImage(url: AppPaths.thumb(shot.keyframeFileName)).frame(width: 112, height: 63).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scene \(shot.sceneIndex + 1) · Shot \(shot.shotIndex + 1)").font(.caption.bold())
                    Text("\(shot.start.timecode) – \(shot.end.timecode)").font(.caption2.monospacedDigit())
                    Text("\(shot.faceCount) faces · \(shot.bodyCount) bodies · conf \(Int(shot.confidence * 100))%").font(.caption2)
                    if shot.needsReview { Pill(text: "Review", color: .orange) }
                }
            }
            if !shot.labels.isEmpty { Text(shot.labels.joined(separator: " · ")).font(.caption2).foregroundStyle(ZMF.muted) }
            Text(shot.cameraNote).font(.caption2).foregroundStyle(ZMF.muted)
            if !shot.dialogue.isEmpty { Text("“\(shot.dialogue)”").font(.caption2).italic() }
            if let line = tagLine { Text(line).font(.caption2).foregroundStyle(.mint) }
            if let pid = productionID {
                Button { showTagger = true } label: { Label("Tag characters", systemImage: "person.crop.rectangle.badge.plus") }
                    .font(.caption).buttonStyle(.borderless)
                    .sheet(isPresented: $showTagger) { TagCharactersView(manifestID: manifestID, shotID: shot.id, productionID: pid) }
            }
            if !shot.reconstruction.isEmpty { Text(shot.reconstruction).font(.caption2) }
            JarvisButton(title: "Write live-action reconstruction") {
                let prompt = "A shot from stylized/animated source footage needs a photorealistic live-action reconstruction plan. Detected: \(shot.labels.joined(separator: ", ")); \(shot.faceCount) faces; \(shot.bodyCount) people; brightness \(String(format: "%.2f", shot.brightness)); \(shot.cameraNote). \(castLine) Describe the live-action scene, realistic human blocking (translate blocky game movement into natural human movement), costume, lighting, camera angle and movement. Do not quote existing dialogue. Under 120 words."
                let r = try await Jarvis.ask(prompt, department: .cinematographer)
                store.mutateManifestShot(manifestID, shot.id) { $0.reconstruction = r }
            }.font(.caption).buttonStyle(.borderless)
        }
    }

    func roleName(_ t: RoleTag) -> String {
        store.production(t.productionID)?.castSlots.first { $0.id == t.slotID }?.roleName ?? "Removed role"
    }

    var tagLine: String? {
        let tags = shot.roleTags ?? []
        if tags.isEmpty { return nil }
        return tags.map { t in t.confirmed ? "✓ \(roleName(t))" : "? \(roleName(t)) \(Int(t.score * 100))%" }.joined(separator: " · ")
    }

    /// Tells JARVIS which cast members are in the shot and who plays them.
    var castLine: String {
        let tags = (shot.roleTags ?? []).filter { $0.confirmed }
        if tags.isEmpty { return "" }
        let parts: [String] = tags.map { t in
            let p = store.production(t.productionID)
            let slot = p?.castSlots.first { $0.id == t.slotID }
            let actor = store.actor(slot?.actorID ?? store.character(slot?.characterID)?.actorID)?.fullName ?? "uncast"
            return "\(slot?.roleName ?? "role") (played by \(actor))"
        }
        return "Characters in shot: " + parts.joined(separator: ", ") + "."
    }
}

struct VideoGenerationStatusView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            Section {
                UnavailableNote(title: "Neural video generation is not available in v0.1.1",
                                detail: "ZMF TUBE will not fake this. Every candidate below was evaluated for a verified iPhone runtime and memory budget. When a compatible model is integrated through an app update, the Shot Studio's Generate button will enable and every clip will be labeled AI generated.")
            }
            Section("Evaluated video models") {
                ForEach(store.db.models.filter { $0.category == .video }) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(m.name).bold(); Spacer(); StatusBadge(status: m.status) }
                        Text("\(m.approxSize) · \(m.license) · runtime: \(m.runtime)").font(.caption2).foregroundStyle(ZMF.muted)
                        Text(m.testNote).font(.caption2)
                    }
                }
            }
            Section("What you can do today") {
                Text("• Film shots with the iPhone camera and cast them with your digital actors' voices\n• Import authorized footage per shot\n• Analyze source footage into a scene manifest and shot plan\n• Voice all dialogue on-device and assemble a real MP4 episode")
                    .font(.footnote)
            }
        }
        .navigationTitle("Video generation")
    }
}
