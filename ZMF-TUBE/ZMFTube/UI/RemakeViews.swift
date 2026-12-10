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
    @State private var targetProduction: UUID?

    var body: some View {
        if let m = store.manifest(for: videoID) {
            List {
                Section("Summary") {
                    LabeledContent("Shots", value: "\(m.shots.count)")
                    LabeledContent("Scenes", value: "\(Set(m.shots.map { $0.sceneIndex }).count)")
                    LabeledContent("Flagged for review", value: "\(m.shots.filter { $0.needsReview }.count)")
                    Text(m.transcriptionNote).font(.caption)
                    Button("Export manifest JSON") { exportURL = exportJSON(m) }
                    Picker("Send shots to production", selection: $targetProduction) {
                        Text("Choose…").tag(UUID?.none)
                        ForEach(store.db.productions) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Button("Create episode from this manifest") { createEpisode(m) }.disabled(targetProduction == nil)
                }
                ForEach(m.shots) { s in
                    ManifestShotRow(manifestID: m.id, shot: s)
                }
            }
            .navigationTitle("Scene manifest")
            .sheet(item: Binding(get: { exportURL.map { IdentURL(url: $0) } }, set: { exportURL = $0?.url })) { ShareSheet(items: [$0.url]) }
        } else {
            Text("No manifest.")
        }
    }

    func exportJSON(_ m: SceneManifest) -> URL? {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        let url = AppPaths.exports.appendingPathComponent("manifest-\(m.id.uuidString.prefix(8)).json")
        do { try enc.encode(m).write(to: url); return url } catch { return nil }
    }

    /// Turns detected shots into a planned episode. Dialogue is kept only when the production has adaptation rights.
    func createEpisode(_ m: SceneManifest) {
        guard var p = store.production(targetProduction), let src = store.video(videoID) else { return }
        let keepDialogue = p.rightsConfirmed && src.provenance.rights != .referenceOnly
        let n = (p.episodes.filter { $0.season == 1 }.map { $0.number }.max() ?? 0) + 1
        var e = Episode(season: 1, number: n, title: "From \(src.title)")
        e.shots = m.shots.map { ms in
            var s = Shot(heading: "SCENE \(ms.sceneIndex + 1) / SHOT \(ms.shotIndex + 1)")
            s.description = "Source \(ms.start.timecode)–\(ms.end.timecode). \(ms.labels.joined(separator: ", ")). \(ms.faceCount) faces, \(ms.bodyCount) bodies."
            s.camera = ms.cameraNote
            s.targetDuration = max(1, ms.end - ms.start)
            s.reconstructionPlan = ms.reconstruction
            if keepDialogue && !ms.dialogue.isEmpty { s.dialogue = [DialogueLine(speaker: "", text: ms.dialogue)] }
            s.status = .needsFootage
            return s
        }
        p.episodes.append(e)
        p.sourceVideoID = videoID
        store.update(p)
    }
}

struct ManifestShotRow: View {
    @EnvironmentObject var store: AppStore
    let manifestID: UUID
    let shot: ManifestShot
    @State private var expanded = false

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
            if !shot.reconstruction.isEmpty { Text(shot.reconstruction).font(.caption2) }
            JarvisButton(title: "Write live-action reconstruction") {
                let prompt = "A shot from stylized/animated source footage needs a photorealistic live-action reconstruction plan. Detected: \(shot.labels.joined(separator: ", ")); \(shot.faceCount) faces; \(shot.bodyCount) people; brightness \(String(format: "%.2f", shot.brightness)); \(shot.cameraNote). Describe the live-action scene, realistic human blocking (translate blocky game movement into natural human movement), costume, lighting, camera angle and movement. Do not quote existing dialogue. Under 120 words."
                let r = try await Jarvis.ask(prompt, department: .cinematographer)
                if let mi = store.db.manifests.firstIndex(where: { $0.id == manifestID }),
                   let si = store.db.manifests[mi].shots.firstIndex(where: { $0.id == shot.id }) {
                    store.db.manifests[mi].shots[si].reconstruction = r
                }
            }.font(.caption)
        }
    }
}

struct VideoGenerationStatusView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            Section {
                UnavailableNote(title: "Neural video generation is not available in v0.1.0",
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
