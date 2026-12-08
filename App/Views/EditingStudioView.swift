// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Editing Studio (spec §19), Live-Action Transformation Studio (spec §17) and Sound Studio (spec §20).

import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ZMFCore

// MARK: - Editing

struct EditingStudioView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @AppStorage("currentProduction") private var currentID = ""
    @State private var undo = UndoStack<Timeline>()
    @State private var selected: UUID?
    @State private var player: AVPlayer?
    @State private var settings = ExportSettings()
    @State private var exporting = false
    @State private var exportProgress = 0.0
    @State private var message: String?
    @State private var exported: URL?
    @State private var zoom = 40.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ProductionPicker(selection: $currentID)
                if let p = store.current(currentID) {
                    preview(p)
                    toolbar(p)
                    timelineView(p)
                    if let id = selected, let found = find(p.timeline, id) { inspector(p, kind: found.0, clip: found.1) }
                    exportPanel(p)
                } else {
                    EmptyState(icon: "timeline.selection", title: "Choose a production", message: "Assemble rendered shots into a timeline, then export.")
                }
            }.padding()
        }
        .studioBackground()
        .navigationTitle("Editing Studio")
    }

    func preview(_ p: Production) -> some View {
        VStack {
            if let player { VideoPlayer(player: player).aspectRatio(p.aspectRatio == .vertical ? 9 / 16 : 16 / 9, contentMode: .fit).frame(maxHeight: 320) }
            Button { Task { await buildPreview(p) } } label: { Label("Preview timeline", systemImage: "play.rectangle") }.buttonStyle(GoldButtonStyle(prominent: false))
            Text("Preview omits title overlays; they are burned in on export.").font(.caption2).foregroundStyle(.secondary)
        }.panel()
    }

    func toolbar(_ p: Production) -> some View {
        HStack {
            Button { mutate(p) { t in t = Assembler.buildTimeline(for: p, approvedOnly: false, scoreFile: score(p), ambienceFile: nil) } } label: { Label("Auto-assemble", systemImage: "wand.and.stars") }
            Spacer()
            Button { if let prev = undo.undo(current: p.timeline) { store.update(p.id) { $0.timeline = prev } } } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!undo.canUndo).accessibilityLabel("Undo")
            Button { if let next = undo.redo(current: p.timeline) { store.update(p.id) { $0.timeline = next } } } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!undo.canRedo).accessibilityLabel("Redo")
            Slider(value: $zoom, in: 10...120).frame(width: 90).accessibilityLabel("Timeline zoom")
        }.font(.callout)
    }

    func score(_ p: Production) -> String? { p.timeline.track(.music)?.clips.first?.assetFile }

    func timelineView(_ p: Production) -> some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(format: "Runtime %.0f:%02.0f", (p.timeline.duration / 60).rounded(.down), p.timeline.duration.truncatingRemainder(dividingBy: 60)))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                ForEach(p.timeline.tracks) { t in
                    HStack(spacing: 0) {
                        Text(t.name).font(.caption2).frame(width: 64, alignment: .leading).foregroundStyle(t.muted ? .secondary : Theme.goldLight)
                            .onTapGesture { mutate(p) { tl in tl.mutateTrack(t.kind) { $0.muted.toggle() } } }
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.04)).frame(width: max(300, p.timeline.duration * zoom), height: 30)
                            ForEach(t.clips) { c in
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(color(t.kind).opacity(selected == c.id ? 0.95 : 0.6))
                                    .overlay(Text(c.text ?? (c.assetFile as NSString).lastPathComponent).font(.system(size: 8)).lineLimit(1).padding(2), alignment: .leading)
                                    .frame(width: max(6, (c.end - c.start) * zoom), height: 26)
                                    .offset(x: c.start * zoom)
                                    .onTapGesture { selected = c.id }
                            }
                        }
                    }
                }
            }.padding(8)
        }.panel()
    }

    func color(_ k: TrackKind) -> Color {
        switch k { case .video: .blue; case .dialogue: .green; case .music: .purple; case .effects: .orange; case .titles, .subtitles: Theme.gold; case .overlay: .pink }
    }

    func find(_ t: Timeline, _ id: UUID) -> (TrackKind, Clip)? {
        for tr in t.tracks { if let c = tr.clips.first(where: { $0.id == id }) { return (tr.kind, c) } }
        return nil
    }

    func editClip(_ p: Production, _ id: UUID, _ f: @escaping (inout Clip) -> Void) {
        mutate(p) { t in
            for ti in t.tracks.indices { if let ci = t.tracks[ti].clips.firstIndex(where: { $0.id == id }) { f(&t.tracks[ti].clips[ci]) } }
            t.ripple(.video)
        }
    }

    func inspector(_ p: Production, kind: TrackKind, clip c: Clip) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Clip", subtitle: "\(kind.rawValue) · starts \(String(format: "%.1f", c.start)) s")
            Stepper(String(format: "Duration %.1f s", c.duration), value: Binding(get: { c.duration }, set: { v in editClip(p, c.id) { $0.duration = v } }), in: 0.5...600, step: 0.5)
            Stepper(String(format: "Trim in %.1f s", c.inPoint), value: Binding(get: { c.inPoint }, set: { v in editClip(p, c.id) { $0.inPoint = v } }), in: 0...600, step: 0.25)
            if kind == .video {
                LabeledContent(String(format: "Speed %.2f×", c.speed)) { Slider(value: Binding(get: { c.speed }, set: { v in editClip(p, c.id) { $0.speed = v } }), in: 0.25...4) }
                LabeledContent(String(format: "Crop %.0f%%", c.crop * 100)) { Slider(value: Binding(get: { c.crop }, set: { v in editClip(p, c.id) { $0.crop = v } }), in: 0...0.4) }
                Picker("Transition in", selection: Binding(get: { c.transition }, set: { v in editClip(p, c.id) { $0.transition = v } })) { ForEach(TransitionKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Grade", selection: Binding(get: { c.grade }, set: { v in editClip(p, c.id) { $0.grade = v } })) { ForEach(ColorGrade.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                Button("Fade in / out") { editClip(p, c.id) { $0.opacityKeys = [Keyframe(time: 0, value: 0), Keyframe(time: 0.5, value: 1), Keyframe(time: max(0.6, c.duration - 0.5), value: 1), Keyframe(time: c.duration, value: 0)] } }
            } else if kind == .titles || kind == .subtitles {
                TextField("Text", text: Binding(get: { c.text ?? "" }, set: { v in editClip(p, c.id) { $0.text = v } }))
            } else {
                LabeledContent(String(format: "Volume %.0f%%", c.volume * 100)) { Slider(value: Binding(get: { c.volume }, set: { v in editClip(p, c.id) { $0.volume = v } }), in: 0...1.5) }
            }
            HStack {
                Button("Split at middle") { split(p, c, kind) }
                Spacer()
                Button("Delete", role: .destructive) { mutate(p) { t in t.mutateTrack(kind) { $0.clips.removeAll { $0.id == c.id } }; t.ripple(.video) }; selected = nil }
            }.font(.callout)
        }.panel()
    }

    func split(_ p: Production, _ c: Clip, _ kind: TrackKind) {
        mutate(p) { t in
            t.mutateTrack(kind) { tr in
                guard let i = tr.clips.firstIndex(where: { $0.id == c.id }) else { return }
                let half = c.duration / 2
                tr.clips[i].duration = half
                var b = c; b.id = UUID(); b.inPoint = c.inPoint + half; b.duration = half; b.start = tr.clips[i].end; b.transition = .cut
                tr.clips.insert(b, at: i + 1)
            }
            t.ripple(.video)
        }
    }

    func exportPanel(_ p: Production) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Export", subtitle: "Saved to Files › On My iPhone › ZMF Mago › Final Cuts")
            Picker("Resolution", selection: $settings.resolution) { ForEach(ExportResolution.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Picker("Codec", selection: $settings.codec) { ForEach(ExportCodec.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Picker("Container", selection: $settings.container) { ForEach(ExportContainer.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            Picker("Aspect", selection: $settings.aspect) { ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) } }
            Picker("Frame rate", selection: $settings.fps) { ForEach(ExportSettings.supportedFPS, id: \.self) { Text("\($0) fps").tag($0) } }.pickerStyle(.segmented)
            ForEach(settings.validate(), id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            Text("Shots are generated at 512×512 and composed at the export size; 1080p/4K exports are upscaled, not native AI resolution.").font(.caption2).foregroundStyle(.secondary)
            if exporting { ProgressView(value: exportProgress).tint(Theme.gold) }
            Button { Task { await export(p) } } label: { Label("Export final cut", systemImage: "square.and.arrow.up.on.square") }.buttonStyle(GoldButtonStyle()).disabled(exporting)
            if let u = exported { ShareLink(item: u) { Label("Share \(u.lastPathComponent)", systemImage: "square.and.arrow.up") } }
            if let m = message { Text(m).font(.caption) }
        }.panel()
        .onAppear { settings.aspect = p.aspectRatio }
    }

    func mutate(_ p: Production, _ f: (inout Timeline) -> Void) {
        undo.push(p.timeline)
        store.update(p.id) { f(&$0.timeline) }
    }

    func buildPreview(_ p: Production) async {
        do {
            var s = settings; s.resolution = .p720
            let built = try await Assembler.build(p.timeline, base: AppPaths.production(p.id), settings: s)
            built.video.animationTool = nil      // Core Animation tool is export-only
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.video
            item.audioMix = built.audioMix
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player = AVPlayer(playerItem: item); player?.play()
            message = nil
        } catch { message = error.localizedDescription }
    }

    func export(_ p: Production) async {
        exporting = true; exportProgress = 0; message = nil
        defer { exporting = false }
        do {
            exported = try await director.exportFinalCut(p.id, settings: settings) { v in Task { @MainActor in exportProgress = v } }
            message = "Exported. Added to ZMF+."
        } catch { message = error.localizedDescription }
    }
}

// MARK: - Live-action transformation

struct CameraCapture: UIViewControllerRepresentable {
    var onFinish: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        c.mediaTypes = [UTType.movie.identifier]
        c.videoQuality = .typeHigh
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (URL?) -> Void
        init(onFinish: @escaping (URL?) -> Void) { self.onFinish = onFinish }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.mediaURL] as? URL); picker.dismiss(animated: true)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil); picker.dismiss(animated: true) }
    }
}

struct TransformStudioView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @EnvironmentObject var queue: RenderQueue
    @AppStorage("currentProduction") private var currentID = ""
    @State private var shotID: UUID?
    @State private var showCamera = false
    @State private var showImporter = false
    @State private var preview: UIImage?
    @State private var message: String?

    var body: some View {
        Form {
            Section { ProductionPicker(selection: $currentID) }
            if let p = store.current(currentID) {
                Section("Target shot") {
                    Picker("Shot", selection: $shotID) {
                        Text("Choose").tag(UUID?.none)
                        ForEach(p.shots) { Text("\($0.code) — \($0.action.prefix(30))").tag(Optional($0.id)) }
                    }
                }
                Section("Your performance") {
                    Button { showCamera = true } label: { Label("Record with iPhone camera", systemImage: "camera") }.disabled(shotID == nil)
                    Button { showImporter = true } label: { Label("Import existing footage", systemImage: "film") }.disabled(shotID == nil)
                    Text("Footage stays on this iPhone. Vision person segmentation isolates you; the background is replaced with the shot's generated environment, with a soft shadow and colour matching. Digital co-stars are composited from cast reference photos.").font(.caption2).foregroundStyle(.secondary)
                }
                if let sid = shotID, let s = p.shots.first(where: { $0.id == sid }) {
                    Section("Preview") {
                        if let f = s.sourceFootageFile, let u = store.url(p, f) {
                            Button("Preview segmentation on first frame") { Task { await segment(u) } }
                            if let img = preview { Image(uiImage: img).resizable().scaledToFit().background(Color.green.opacity(0.25)) }
                        } else { Text("No footage attached to \(s.code) yet.").font(.caption) }
                        Button("Queue live-action composite") {
                            store.update(p.id) { q in if let i = q.shots.firstIndex(where: { $0.id == sid }) { q.shots[i].backend = .liveAction; q.shots[i].method = .recorded } }
                            queue.enqueue(RenderJob(productionID: p.id, shotID: sid, kind: .liveActionComposite, title: "Live action \(s.code)", profile: .hybridLiveAction))
                            message = "Queued."
                        }.disabled(s.sourceFootageFile == nil)
                        MethodLabel(text: PerformanceMethod.recorded.rawValue)
                    }
                }
                if let m = message { Text(m).font(.caption) }
            }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Live-Action Studio")
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture { url in
                showCamera = false
                if let url, let sid = shotID, let p = store.current(currentID) { attach(p.id, sid, url) }
            }.ignoresSafeArea()
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]) { r in
            if case .success(let u) = r, let sid = shotID, let p = store.current(currentID) { attach(p.id, sid, u) }
        }
    }

    func attach(_ pid: UUID, _ sid: UUID, _ url: URL) {
        do { try director.importFootage(pid, shotID: sid, from: url); message = "Footage attached." } catch { message = error.localizedDescription }
    }

    func segment(_ url: URL) async {
        guard let thumb = await RenderEngine.thumbnail(url, at: 0.5)?.cgImage, let c = RenderEngine.cutout(thumb) else { message = "Segmentation found no person."; return }
        preview = UIImage(cgImage: c)
    }
}

// MARK: - Sound

struct SoundStudioView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @AppStorage("currentProduction") private var currentID = ""
    @State private var mood: ScoreMood = .emotional
    @State private var seconds = 60.0
    @State private var ambience: ProceduralAudio.Ambience = .roomTone
    @State private var foley: ProceduralAudio.Foley = .footsteps
    @State private var player: AVAudioPlayer?
    @State private var message: String?

    var body: some View {
        Form {
            Section { ProductionPicker(selection: $currentID) }
            Section("Honesty note") {
                Text("Score, ambience and foley are synthesized procedurally on this iPhone by ZMF's own code (original output). Neural music generation is not integrated in V0.1.0.").font(.caption)
            }
            if let p = store.current(currentID) {
                Section("Score") {
                    Picker("Mood", selection: $mood) { ForEach(ScoreMood.allCases) { Text($0.rawValue).tag($0) } }
                    Stepper("Length \(Int(seconds)) s", value: $seconds, in: 10...600, step: 10)
                    Button("Compose & preview") { run { try director.generateScore(p.id, mood: mood, seconds: seconds) } addTo: p.id }
                }
                Section("Ambience") {
                    Picker("Ambience", selection: $ambience) { ForEach(ProceduralAudio.Ambience.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Button("Generate & preview") { run { try director.generateAmbience(p.id, kind: ambience, seconds: 30) } addTo: p.id }
                }
                Section("Foley") {
                    Picker("Effect", selection: $foley) { ForEach(ProceduralAudio.Foley.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Button("Generate & preview") {
                        run {
                            let name = "media/foley-\(foley.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")).wav"
                            try Assembler.writeWAV(ProceduralAudio.foley(foley), rate: 44100, to: AppPaths.production(p.id).appendingPathComponent(name))
                            return name
                        } addTo: p.id
                    }
                }
                if let m = message { Text(m).font(.caption) }
            }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Sound Studio")
    }

    /// Generates a file, plays it, and adds it to the matching timeline track.
    func run(_ make: () throws -> String, addTo id: UUID) {
        do {
            let rel = try make()
            let url = AppPaths.production(id).appendingPathComponent(rel)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            player = try AVAudioPlayer(contentsOf: url); player?.play()
            let dur = player?.duration ?? 5
            let kind: TrackKind = rel.contains("score") ? .music : .effects
            store.update(id) { p in
                if kind == .music { p.timeline.mutateTrack(.music) { $0.clips.removeAll() } }
                var c = Clip(assetFile: rel, start: 0, duration: dur); c.volume = kind == .music ? 0.6 : 0.8
                p.timeline.mutateTrack(kind) { $0.clips.append(c) }
            }
            message = "Added \((rel as NSString).lastPathComponent) to the \(kind.rawValue) track."
        } catch { message = error.localizedDescription }
    }
}
