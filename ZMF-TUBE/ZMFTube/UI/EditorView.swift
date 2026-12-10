import SwiftUI
import UIKit
import AVKit
import UniformTypeIdentifiers

struct EditClip: Identifiable, Hashable {
    var id = UUID()
    var videoID: UUID
    var trimStart: Double = 0
    var trimEnd: Double = 0
    var duration: Double
    var keepAudio = true
}

/// Native non-destructive editor: sources are never modified; the timeline is an edit list.
struct EditorView: View {
    @EnvironmentObject var store: AppStore
    @State private var clips: [EditClip] = []
    @State private var showAdd = false
    @State private var showMusic = false
    @State private var musicURL: URL?
    @State private var musicVolume: Double = 0.25
    @State private var aspect: AspectChoice = .landscape
    @State private var title = "Untitled edit"
    @State private var exporting = false
    @State private var status: String?
    @State private var preview: AVPlayer?

    var total: Double { clips.reduce(0) { $0 + max(0, ($1.trimEnd > 0 ? $1.trimEnd : $1.duration) - $1.trimStart) } }

    var body: some View {
        List {
            Section {
                TextField("Title", text: $title)
                Picker("Aspect", selection: $aspect) { ForEach(AspectChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                LabeledContent("Programme length", value: total.timecode)
            }
            Section {
                timelineStrip
                ForEach($clips) { $c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            FileImage(url: AppPaths.thumb(store.video(c.videoID)?.thumbnailFileName)).frame(width: 64, height: 36).clipShape(RoundedRectangle(cornerRadius: 4))
                            Text(store.video(c.videoID)?.title ?? "Missing").font(.caption.bold()).lineLimit(1)
                            Spacer()
                            Button { previewClip(c) } label: { Image(systemName: "play.circle") }.buttonStyle(.borderless)
                        }
                        HStack { Text(String(format: "In %.1f", c.trimStart)).font(.caption2).frame(width: 52, alignment: .leading); Slider(value: $c.trimStart, in: 0...max(0.1, c.duration)) }
                        HStack {
                            Text(String(format: "Out %.1f", c.trimEnd > 0 ? c.trimEnd : c.duration)).font(.caption2).frame(width: 52, alignment: .leading)
                            Slider(value: Binding(get: { c.trimEnd > 0 ? c.trimEnd : c.duration }, set: { c.trimEnd = $0 }), in: 0...max(0.1, c.duration))
                        }
                        Toggle("Keep clip audio", isOn: $c.keepAudio).font(.caption2)
                        Button("Split at midpoint") { split(c.id) }.font(.caption2).buttonStyle(.borderless)
                    }
                }
                .onMove { clips.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { clips.remove(atOffsets: $0) }
                Button { showAdd = true } label: { Label("Add clips", systemImage: "plus") }
            } header: { Text("Timeline") }
            Section("Audio") {
                Button { showMusic = true } label: { Label(musicURL == nil ? "Add authorized music track" : "Music: \(musicURL!.lastPathComponent)", systemImage: "music.note") }
                if musicURL != nil {
                    HStack { Text("Music level"); Slider(value: $musicVolume, in: 0...1) }
                    Button("Remove music", role: .destructive) { musicURL = nil }
                }
                Text("Only add music you own or are licensed to use.").font(.caption2).foregroundStyle(ZMF.muted)
            }
            if let preview {
                Section("Preview") { VideoPlayer(player: preview).frame(height: 210) }
            }
            Section {
                Button { Task { await export() } } label: {
                    HStack { if exporting { ProgressView() }; Text("Export MP4 to ZMF TUBE").bold() }
                }.disabled(clips.isEmpty || exporting)
                if let status { Text(status).font(.caption) }
            } footer: { Text("Rendered with AVFoundation on this iPhone. Colour grading, transitions and burned-in subtitles are not implemented in v0.1.0; subtitles export as .srt from episode assembly.") }
        }
        .toolbar { EditButton() }
        .navigationTitle("Video editor")
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                List(store.db.videos.filter { $0.fileName != nil && $0.playbackSupported }) { v in
                    Button { clips.append(EditClip(videoID: v.id, duration: v.duration)) } label: {
                        HStack {
                            FileImage(url: AppPaths.thumb(v.thumbnailFileName)).frame(width: 80, height: 45).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading) { Text(v.title).font(.footnote); Text(v.duration.timecode).font(.caption2) }
                        }
                    }
                }
                .navigationTitle("Add clips")
                .toolbar { Button("Done") { showAdd = false } }
            }
        }
        .fileImporter(isPresented: $showMusic, allowedContentTypes: MediaImporter.audioTypes) { r in
            if case .success(let u) = r, let name = try? MediaImporter.copyIn(u, to: AppPaths.audio) {
                musicURL = AppPaths.audio.appendingPathComponent(name)
            }
        }
    }

    var timelineStrip: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(clips) { c in
                    let len = max(0.1, (c.trimEnd > 0 ? c.trimEnd : c.duration) - c.trimStart)
                    RoundedRectangle(cornerRadius: 3).fill(ZMF.red.opacity(0.8))
                        .frame(width: max(4, g.size.width * len / max(total, 0.1) - 2))
                }
            }
        }.frame(height: 22)
    }

    func split(_ id: UUID) {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return }
        let c = clips[i]
        let end = c.trimEnd > 0 ? c.trimEnd : c.duration
        let mid = (c.trimStart + end) / 2
        var a = c; a.trimEnd = mid
        var b = c; b.id = UUID(); b.trimStart = mid; b.trimEnd = end
        clips[i] = a
        clips.insert(b, at: i + 1)
    }

    func previewClip(_ c: EditClip) {
        guard let f = store.video(c.videoID)?.fileName else { return }
        let p = AVPlayer(url: AppPaths.media.appendingPathComponent(f))
        p.seek(to: CMTime(seconds: c.trimStart, preferredTimescale: 600))
        preview = p
        p.play()
    }

    func export() async {
        exporting = true; status = "Rendering…"
        defer { exporting = false }
        let tl: [TimelineClip] = clips.compactMap { c in
            guard let f = store.video(c.videoID)?.fileName else { return nil }
            var t = TimelineClip(url: AppPaths.media.appendingPathComponent(f), trimStart: c.trimStart, trimEnd: c.trimEnd)
            t.keepSourceAudio = c.keepAudio
            return t
        }
        do {
            let out = try await Assembler.assemble(clips: tl, music: musicURL, musicVolume: Float(musicVolume), aspect: aspect,
                                                   outputName: "edit-\(UUID().uuidString.prefix(6))")
            var prov = Provenance()
            prov.source = "Edited in ZMF TUBE from \(tl.count) clips"
            let srcRights = clips.compactMap { store.video($0.videoID)?.provenance.rights }
            prov.rights = srcRights.allSatisfy { $0 == .ownedOriginal } ? .ownedOriginal : .unknown
            let v = try await MediaImporter.importVideo(from: out, title: title, origin: .edited, provenance: prov, visibility: .privateVideo, move: true)
            status = "Exported \(v.duration.timecode) — saved privately in Library → All my videos."
        } catch {
            status = error.localizedDescription
        }
    }
}
