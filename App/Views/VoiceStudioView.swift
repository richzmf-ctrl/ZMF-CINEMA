// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Voice Studio (spec §11): record or import natural speech, quality checks, profile build
// (MOSS reference conditioning), test lines with delivery controls, deletion & revocation.

import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct VoiceStudioView: View {
    @EnvironmentObject var store: StudioStore
    var body: some View {
        List {
            Section { Text("Voices are cloned on this iPhone with MOSS-TTS-Nano (reference-conditioned, no transcript required). Without that model, lines use standard iOS speech and are labelled “not cloning”.").font(.caption) }
            ForEach(store.actors) { a in NavigationLink { VoiceProfileView(actorID: a.id) } label: { ActorRow(actor: a) } }
            if store.actors.isEmpty { Text("Create a digital actor in Casting first.") }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Voice Studio")
    }
}

struct VoiceProfileView: View {
    let actorID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var models: ModelManager
    @StateObject private var recorder = VoiceRecorder()
    @State private var showImporter = false
    @State private var busy = false
    @State private var report: AudioQualityReport?
    @State private var message: String?
    @State private var testLine = "I've been waiting for this moment my whole life."
    @State private var controls = DeliveryControls()
    @State private var player: AVAudioPlayer?
    @State private var lastEngine: VoiceEngineKind?

    var actor: ActorProfile? { store.actors.first { $0.id == actorID } }

    var body: some View {
        Form {
            if let a = actor {
                Section("Authorization") {
                    Label(a.consent.allowsVoice ? "Voice consent active" : "Voice consent missing or revoked — cloning disabled", systemImage: a.consent.allowsVoice ? "checkmark.shield.fill" : "xmark.shield")
                        .foregroundStyle(a.consent.allowsVoice ? .green : .orange)
                    if !a.consent.allowsVoice { Text("Grant voice consent in the actor's profile (Casting → Actor library).").font(.caption) }
                }
                Section("Samples — speak naturally, any words") {
                    HStack {
                        Button { toggleRecord(a) } label: { Label(recorder.isRecording ? "Stop" : "Record", systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle") }
                            .foregroundStyle(recorder.isRecording ? .red : Theme.gold).disabled(!a.consent.allowsVoice)
                        if recorder.isRecording { ProgressView(value: Double(recorder.level)).tint(.red) }
                        Spacer()
                        Button { showImporter = true } label: { Label("Import", systemImage: "square.and.arrow.down") }.disabled(!a.consent.allowsVoice)
                    }
                    ForEach(a.voice.samples) { s in
                        VStack(alignment: .leading) {
                            HStack { Text(s.fileName).font(.caption); Spacer(); Text(String(format: "%.1f s", s.durationSeconds)).font(.caption.monospacedDigit()) }
                            if let r = s.report { ForEach(r.issues, id: \.self) { Text("• " + $0).font(.caption2).foregroundStyle(.orange) } }
                        }.swipeActions { Button("Delete", role: .destructive) { deleteSample(a, s) } }
                    }
                }
                Section("Voice profile") {
                    Button { Task { await build(a) } } label: { Label(busy ? "Processing…" : "Clean, combine & extract voice conditioning", systemImage: "waveform.badge.magnifyingglass") }
                        .disabled(a.voice.samples.isEmpty || busy || !a.consent.allowsVoice)
                    if let r = report {
                        Text(String(format: "Speech %.1f s · SNR %.0f dB · noise floor %.0f dBFS · clipping %.2f%%", r.speechSeconds, r.snrDB, r.noiseFloorDBFS, r.clippedRatio * 100)).font(.caption.monospacedDigit())
                        Label(r.usableForCloning ? "Usable for cloning" : "Quality too low — see notes", systemImage: r.usableForCloning ? "checkmark" : "exclamationmark.triangle").font(.caption)
                    }
                    LabeledContent("Conditioning clip", value: a.voice.conditioningFile == nil ? "—" : "conditioning.wav")
                    LabeledContent("MOSS reference codes", value: a.voice.referenceCodesFile == nil ? (models.voiceModel == nil ? "Model not installed" : "Not extracted") : "Extracted")
                    Picker("Engine", selection: Binding(get: { a.voice.preferredEngine }, set: { v in var x = a; x.voice.preferredEngine = v; store.save(x) })) {
                        Text(VoiceEngineKind.mossClone.rawValue).tag(VoiceEngineKind.mossClone)
                        Text(VoiceEngineKind.systemTTS.rawValue).tag(VoiceEngineKind.systemTTS)
                    }.pickerStyle(.inline)
                    if a.voice.preferredEngine == .systemTTS {
                        Picker("System voice", selection: Binding(get: { a.voice.systemVoiceIdentifier ?? "" }, set: { v in var x = a; x.voice.systemVoiceIdentifier = v.isEmpty ? nil : v; store.save(x) })) {
                            Text("Default").tag("")
                            ForEach(SystemSpeech.voices, id: \.identifier) { Text("\($0.name) (\($0.language))").tag($0.identifier) }
                        }
                    }
                }
                Section("Test dialogue") {
                    TextField("Line", text: $testLine, axis: .vertical)
                    TextField("Emotion", text: $controls.emotion)
                    LabeledContent("Speed") { Slider(value: $controls.speed, in: 0.7...1.3) }
                    LabeledContent("Pitch (st)") { Slider(value: $controls.pitch, in: -4...4, step: 0.5) }
                    LabeledContent("Volume") { Slider(value: $controls.volume, in: 0.2...1.5) }
                    LabeledContent("Intensity") { Slider(value: $controls.intensity, in: 0...1) }
                    LabeledContent("Pause before (s)") { Slider(value: $controls.pauseBefore, in: 0...1.5) }
                    Toggle("Whisper", isOn: $controls.whisper); Toggle("Shout", isOn: $controls.shout)
                    Button { Task { await test(a) } } label: { Label("Generate & play", systemImage: "play.circle.fill") }.disabled(busy)
                    if let e = lastEngine { MethodLabel(text: "Engine: \(e.rawValue)") }
                    Text("Speed, pitch, whisper and shout are applied as audio processing after synthesis.").font(.caption2).foregroundStyle(.secondary)
                }
                Section("Delete") {
                    Button("Delete voice data (samples, conditioning, codes)", role: .destructive) { deleteVoice(a) }
                    Button("Revoke voice consent and delete voice data", role: .destructive) { var x = a; x.consent.voiceConsent = false; store.save(x); deleteVoice(x) }
                }
                if let m = message { Text(m).font(.caption) }
            }
        }
        .navigationTitle(actor?.name ?? "Voice")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.wav, .mpeg4Audio, .mp3, .audio, .movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, let a = actor { Task { await importFiles(a, urls) } }
        }
    }

    func toggleRecord(_ a: ActorProfile) {
        if recorder.isRecording {
            guard let url = recorder.stop() else { return }
            Task { await addSample(a, url: url, name: url.lastPathComponent) }
        } else {
            let name = "sample-\(UUID().uuidString.prefix(6)).wav"
            do { try recorder.start(to: AppPaths.actor(a.id).appendingPathComponent(name)) } catch { message = error.localizedDescription }
        }
    }

    func importFiles(_ a: ActorProfile, _ urls: [URL]) async {
        for u in urls {
            let access = u.startAccessingSecurityScopedResource()
            defer { if access { u.stopAccessingSecurityScopedResource() } }
            let name = "sample-\(UUID().uuidString.prefix(6)).\(u.pathExtension)"
            let dest = AppPaths.actor(a.id).appendingPathComponent(name)
            do { try FileManager.default.copyItem(at: u, to: dest); await addSample(a, url: dest, name: name) } catch { message = error.localizedDescription }
        }
    }

    func addSample(_ a: ActorProfile, url: URL, name: String) async {
        do {
            let x = try await VoiceEngine.loadMono(url, rate: 24000)
            let r = AudioDSP.analyze(x, sampleRate: 24000)
            var updated = store.actors.first { $0.id == a.id } ?? a
            updated.voice.samples.append(VoiceSample(fileName: name, durationSeconds: r.durationSeconds, report: r))
            store.save(updated)
            message = r.issues.isEmpty ? "Sample looks good." : r.issues.joined(separator: " ")
        } catch { message = error.localizedDescription }
    }

    func build(_ a: ActorProfile) async {
        busy = true; defer { busy = false }
        do {
            let modelDir = models.voiceModel.map { ModelManager.installDirectory(for: $0) }
            let (updated, r) = try await VoiceEngine.shared.buildProfile(actor: a, modelDir: modelDir)
            store.save(updated); report = r
            message = modelDir == nil ? "Conditioning clip saved. Install MOSS-TTS-Nano to extract cloning codes." : "Voice profile ready."
        } catch { message = error.localizedDescription }
    }

    func test(_ a: ActorProfile) async {
        busy = true; defer { busy = false }
        do {
            let out = AppPaths.temp.appendingPathComponent("test-\(UUID().uuidString.prefix(4)).wav")
            let r = try await VoiceEngine.shared.speak(testLine, actor: a, controls: controls, modelDir: models.voiceModel.map { ModelManager.installDirectory(for: $0) }, to: out)
            lastEngine = r.engine
            message = String(format: "Generated %.1f s of audio in %.1f s on device.", r.duration, r.seconds)
            try AVAudioSession.sharedInstance().setCategory(.playback)
            player = try AVAudioPlayer(contentsOf: out); player?.play()
        } catch { message = error.localizedDescription }
    }

    func deleteSample(_ a: ActorProfile, _ s: VoiceSample) {
        try? FileManager.default.removeItem(at: AppPaths.actor(a.id).appendingPathComponent(s.fileName))
        var x = a; x.voice.samples.removeAll { $0.id == s.id }; store.save(x)
    }

    func deleteVoice(_ a: ActorProfile) {
        let dir = AppPaths.actor(a.id)
        for s in a.voice.samples { try? FileManager.default.removeItem(at: dir.appendingPathComponent(s.fileName)) }
        for f in [a.voice.conditioningFile, a.voice.referenceCodesFile].compactMap({ $0 }) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        var x = a; x.voice = VoiceProfile(); store.save(x)
        Task { await VoiceEngine.shared.unload() }
        message = "Voice data deleted from this iPhone."
    }
}
