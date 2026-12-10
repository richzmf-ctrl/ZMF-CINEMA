import SwiftUI
import UIKit
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers

struct ActorStudioView: View {
    @EnvironmentObject var store: AppStore
    @State private var showNew = false
    @State private var query = ""

    var filtered: [DigitalActor] {
        store.actors.filter { query.isEmpty || $0.fullName.lowercased().contains(query.lowercased()) }
    }

    var body: some View {
        List {
            Section {
                Button { showNew = true } label: { Label("Create digital actor", systemImage: "person.crop.circle.badge.plus").font(.headline) }
                Text("Each actor has three independent layers: Appearance DNA (what they look like), Voice DNA (how they sound) and Performance DNA (how they move and act).")
                    .font(.caption).foregroundStyle(ZMF.muted)
            }
            Section("Actor Reference Vault (\(store.actors.count))") {
                if filtered.isEmpty { Text("No actors yet. Create one here, from a custom character, or from a WorldFamilyTree person.").foregroundStyle(ZMF.muted) }
                ForEach(filtered) { a in
                    NavigationLink { ActorDetailView(actorID: a.id) } label: { ActorRow(actor: a) }
                }
                .onDelete { idx in for i in idx { store.deleteActor(filtered[i]) } }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Digital Actor Studio")
        .sheet(isPresented: $showNew) { NewActorSheet() }
    }
}

struct ActorRow: View {
    let actor: DigitalActor
    var body: some View {
        HStack(spacing: 12) {
            InitialsAvatar(name: actor.fullName, hex: "2F80ED", size: 48, imageURL: AppPaths.reference(actor.headshot?.fileName))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(actor.fullName).bold()
                    if actor.identityLocked { Image(systemName: "lock.fill").font(.caption2) }
                }
                Text(actor.origin.rawValue).font(.caption).foregroundStyle(ZMF.muted)
                HStack(spacing: 6) {
                    dot("Look", !actor.references.isEmpty)
                    dot("Voice", actor.voice.kind != .none)
                    dot("Acting", actor.performance.references.contains { $0.descriptors != nil })
                    if !actor.castingEligible { Text("Not castable").font(.caption2).foregroundStyle(.orange) }
                }
            }
        }
    }
    func dot(_ t: String, _ on: Bool) -> some View {
        HStack(spacing: 2) { Circle().fill(on ? Color.green : Color.gray).frame(width: 6, height: 6); Text(t).font(.caption2) }
    }
}

struct NewActorSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var origin: ActorOrigin = .synthetic
    @State private var age = ""
    @State private var look = ""
    @State private var realPerson = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Actor name", text: $name)
                Picker("Created from", selection: $origin) {
                    ForEach([ActorOrigin.synthetic, .textDescription, .photos, .video, .historical], id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Age appearance", text: $age)
                TextField("Description (face, hair, eyes, build)", text: $look, axis: .vertical).lineLimit(3...6)
                Toggle("Based on a real, living person", isOn: $realPerson)
                if realPerson {
                    Text("You'll need to record that person's permission for their likeness and voice before this actor can be cast.").font(.caption).foregroundStyle(.orange)
                }
            }
            .navigationTitle("New actor")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        var a = DigitalActor(fullName: name)
                        a.origin = origin
                        a.ageAppearance = age
                        a.faceDescription = look
                        a.permissions.subjectIsLiving = realPerson
                        a.isHistoricalInterpretation = origin == .historical
                        a.approvedForCasting = !realPerson
                        store.actors.append(a)
                        dismiss()
                    }.disabled(name.isEmpty)
                }
            }
        }
    }
}

enum ActorTab: String, CaseIterable { case appearance = "Appearance", voice = "Voice", performance = "Performance", rights = "Rights" }

struct ActorDetailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    @Environment(\.dismiss) var dismiss
    let actorID: UUID
    @State private var tab: ActorTab = .appearance

    var binding: Binding<DigitalActor> {
        Binding(get: { store.actor(actorID) ?? DigitalActor(fullName: "Deleted") }, set: { store.update($0) })
    }

    var body: some View {
        let a = binding.wrappedValue
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                FileImage(url: AppPaths.reference(a.headshot?.fileName)).frame(width: 84, height: 104).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Name", text: binding.fullName).font(.title3.bold())
                    Text(a.origin.rawValue).font(.caption).foregroundStyle(ZMF.muted)
                    if a.isHistoricalInterpretation { Pill(text: "Fictional visual interpretation", color: .orange) }
                    Toggle("Approved for casting", isOn: binding.approvedForCasting).font(.caption)
                }
            }.padding()
            Picker("", selection: $tab) { ForEach(ActorTab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal)
            switch tab {
            case .appearance: AppearanceDNAView(actor: binding)
            case .voice: VoiceDNAView(actor: binding)
            case .performance: PerformanceDNAView(actor: binding)
            case .rights: RightsView(actor: binding, onDelete: { store.deleteActor(a); dismiss() })
            }
        }
        .navigationTitle("Actor")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AppearanceDNAView: View {
    @Binding var actor: DigitalActor
    @State private var items: [PhotosPickerItem] = []
    @State private var kind: ReferenceKind = .front

    var body: some View {
        Form {
            Section("Description") {
                LabeledField(label: "Age appearance", text: $actor.ageAppearance)
                LabeledField(label: "Face", text: $actor.faceDescription, axis: .vertical)
                LabeledField(label: "Hair", text: $actor.hairDescription)
                LabeledField(label: "Eyes", text: $actor.eyeDescription)
                LabeledField(label: "Body proportions", text: $actor.bodyDescription)
                LabeledField(label: "Height", text: $actor.height)
            }
            Section {
                Picker("Add as", selection: $kind) { ForEach(ReferenceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                PhotosPicker(selection: $items, maxSelectionCount: 12, matching: .images) {
                    Label("Add authorized reference photos", systemImage: "photo.badge.plus")
                }.disabled(actor.identityLocked)
                if actor.references.isEmpty { Text("No references yet.").foregroundStyle(ZMF.muted) }
                ScrollView(.horizontal) {
                    HStack {
                        ForEach($actor.references) { $r in
                            VStack(spacing: 4) {
                                FileImage(url: AppPaths.reference(r.fileName)).frame(width: 96, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .topTrailing) { if r.approved { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).padding(4) } }
                                Picker("", selection: $r.kind) { ForEach(ReferenceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().font(.caption2)
                                Toggle("Approved", isOn: $r.approved).font(.caption2).toggleStyle(.button).disabled(actor.identityLocked)
                            }
                        }
                    }
                }
                Toggle("Lock visual identity", isOn: $actor.identityLocked)
            } header: { Text("Appearance DNA references") } footer: {
                Text("Approved references are kept in the Actor Reference Vault, separate from ordinary images, and are reused in every production.")
            }
            Section("AI headshot generation") {
                UnavailableNote(title: "Not available in v0.1.0",
                                detail: "No on-device image generation model is integrated yet. Add real photos (with permission) or concept art you made. Generated headshots will be labeled as generated when supported.")
            }
        }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            Task {
                for item in picked {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
                       let name = MediaImporter.saveJPEG(img, folder: AppPaths.references, quality: 0.9) {
                        actor.references.append(ReferenceImage(fileName: name, kind: kind))
                    }
                }
                items = []
            }
        }
    }
}

struct VoiceDNAView: View {
    @Binding var actor: DigitalActor
    @EnvironmentObject var voice: VoiceEngine
    @EnvironmentObject var store: AppStore
    @State private var previewText = "Hi, I'm ready for my first scene."
    @State private var showAudioImport = false
    @State private var newWord = ""
    @State private var newSay = ""

    var body: some View {
        Form {
            Section {
                Picker("Voice type", selection: $actor.voice.kind) { ForEach(VoiceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                if actor.voice.kind == .systemVoice {
                    Picker("System voice", selection: $actor.voice.voiceIdentifier) {
                        Text("Default").tag(String?.none)
                        ForEach(VoiceEngine.englishVoices, id: \.identifier) { v in Text(VoiceEngine.describe(v)).tag(Optional(v.identifier)) }
                    }
                    Text("Tip: download Enhanced/Premium voices in iOS Settings → Accessibility → Spoken Content for more natural speech.").font(.caption2).foregroundStyle(ZMF.muted)
                }
                if actor.voice.kind == .personalVoice {
                    Button("Request Personal Voice access") { voice.requestPersonalVoice() }
                    Text("Status: \(voice.personalVoiceStatus)").font(.caption)
                    Picker("Personal Voice", selection: $actor.voice.voiceIdentifier) {
                        Text("Choose…").tag(String?.none)
                        ForEach(VoiceEngine.personalVoices, id: \.identifier) { v in Text(v.name).tag(Optional(v.identifier)) }
                    }
                    Text("Personal Voice is created by the device owner in iOS Settings and can only be used with their authorization.").font(.caption2).foregroundStyle(ZMF.muted)
                }
                if actor.voice.kind == .clonedModel {
                    UnavailableNote(title: "Reference-audio cloning unavailable",
                                    detail: "No cloning model (Chatterbox, OpenVoice…) has a verified iOS runtime in v0.1.0. Lines for this actor are rendered with a default system voice and labeled as such — never as a clone.")
                }
                VStack {
                    HStack { Text("Rate"); Slider(value: $actor.voice.rate, in: 0.3...0.65) }
                    HStack { Text("Pitch"); Slider(value: $actor.voice.pitch, in: 0.6...1.6) }
                }
                LabeledField(label: "Accent / delivery notes", text: $actor.voice.accentNote)
                TextField("Preview line", text: $previewText)
                Button { voice.preview(previewText, voice: actor.voice) } label: { Label("Preview voice", systemImage: "play.circle") }
            } header: { Text("Voice DNA") }

            Section {
                Button {
                    Task {
                        if voice.isRecording {
                            if let rec = voice.stopRecording() {
                                actor.voice.samples.append(VoiceSample(fileName: rec.0, duration: rec.1, authorized: true, note: "Recorded in ZMF TUBE"))
                            }
                        } else { _ = await voice.startRecording() }
                    }
                } label: {
                    Label(voice.isRecording ? "Stop recording" : "Record a voice sample", systemImage: voice.isRecording ? "stop.circle.fill" : "mic.circle")
                        .foregroundStyle(voice.isRecording ? Color.red : ZMF.red)
                }
                Button { showAudioImport = true } label: { Label("Import WAV / MP3 / M4A / AAC", systemImage: "square.and.arrow.down") }
                ForEach($actor.voice.samples) { $s in
                    HStack {
                        Button { voice.play(AppPaths.audio.appendingPathComponent(s.fileName)) } label: { Image(systemName: "play.fill") }.buttonStyle(.borderless)
                        VStack(alignment: .leading) {
                            Text(s.note.isEmpty ? s.fileName : s.note).font(.caption)
                            Text(s.duration.timecode).font(.caption2).foregroundStyle(ZMF.muted)
                        }
                        Spacer()
                        Toggle("Authorized", isOn: $s.authorized).labelsHidden()
                    }
                }.onDelete { actor.voice.samples.remove(atOffsets: $0) }
                if let e = voice.lastError { Text(e).font(.caption).foregroundStyle(.red) }
            } header: { Text("Authorized voice samples") } footer: {
                Text("Samples are stored locally for future cloning models. Only use recordings you own or have permission to use.")
            }

            Section("Pronunciation dictionary") {
                ForEach(actor.voice.pronunciations.keys.sorted(), id: \.self) { k in
                    HStack { Text(k).bold(); Text("→ \(actor.voice.pronunciations[k] ?? "")") }
                }
                HStack {
                    TextField("Word", text: $newWord)
                    TextField("Say as", text: $newSay)
                    Button("Add") { actor.voice.pronunciations[newWord] = newSay; newWord = ""; newSay = "" }.disabled(newWord.isEmpty || newSay.isEmpty)
                }
            }
            Section { Button("Delete this actor's voice data", role: .destructive) { store.deleteVoice(of: actor.id) } }
        }
        .fileImporter(isPresented: $showAudioImport, allowedContentTypes: MediaImporter.audioTypes + MediaImporter.videoTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                for u in urls {
                    if let name = try? MediaImporter.copyIn(u, to: AppPaths.audio) {
                        let info = await MediaImporter.inspect(AppPaths.audio.appendingPathComponent(name))
                        actor.voice.samples.append(VoiceSample(fileName: name, duration: info.duration, authorized: false, note: u.lastPathComponent))
                    }
                }
            }
        }
    }
}

struct PerformanceDNAView: View {
    @Binding var actor: DigitalActor
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    @State private var emotion: EmotionCategory = .conversation
    @State private var item: PhotosPickerItem?
    @State private var showFiles = false

    var body: some View {
        Form {
            Section {
                Text("Add authorized reference videos showing how this actor should walk, react and deliver lines. ZMF TUBE extracts body-pose sequences and timing with Apple Vision. This is motion extraction — not neural actor training — and it never changes the actor's face or voice.")
                    .font(.caption).foregroundStyle(ZMF.muted)
                Picker("Category", selection: $emotion) { ForEach(EmotionCategory.allCases) { Text($0.rawValue).tag($0) } }
                PhotosPicker(selection: $item, matching: .videos) { Label("Add reference video from Photos", systemImage: "video.badge.plus") }
                Button { showFiles = true } label: { Label("Add reference video from Files", systemImage: "folder") }
            }
            ForEach(EmotionCategory.allCases) { cat in
                let refs = actor.performance.references.filter { $0.emotion == cat }
                if !refs.isEmpty {
                    Section(cat.rawValue) {
                        ForEach(refs) { r in referenceRow(r) }
                    }
                }
            }
            Section("Fine-tuning") {
                UnavailableNote(title: "On-device actor fine-tuning unavailable",
                                detail: "No verified on-device training implementation exists for a video model in v0.1.0, so nothing is trained. Pose sequences are stored for pose-conditioned generation when a compatible model is integrated.")
            }
        }
        .onChange(of: item) { _, it in
            guard let it else { return }
            Task {
                if let movie = try? await it.loadTransferable(type: MovieFile.self) { add(movie.url, move: true) }
                item = nil
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: MediaImporter.videoTypes) { result in
            if case .success(let u) = result { add(u, move: false) }
        }
    }

    func add(_ url: URL, move: Bool) {
        guard let name = try? MediaImporter.copyIn(url, to: AppPaths.references, move: move) else { return }
        actor.performance.references.append(PerformanceReference(videoFileName: name, emotion: emotion))
    }

    @ViewBuilder func referenceRow(_ r: PerformanceReference) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "figure.walk.motion")
                Text(r.addedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                Spacer()
                Toggle("Authorized", isOn: Binding(get: { r.authorized }, set: { v in
                    if let i = actor.performance.references.firstIndex(where: { $0.id == r.id }) { actor.performance.references[i].authorized = v }
                })).labelsHidden()
            }
            if let d = r.descriptors {
                Text(d.summary.capitalized).font(.footnote.bold())
                Text(String(format: "Motion %.2f · Head %.2f · Hands %.2f · Upright %.2f · Tempo %.0f%% · %d/%d frames with pose",
                            d.motionEnergy, d.headMovement, d.handMovement, d.postureUpright, d.tempo * 100, d.framesWithBody, d.framesAnalyzed))
                    .font(.caption2).foregroundStyle(ZMF.muted)
            } else {
                let job = store.db.jobs.last { $0.kind == .extractPerformance && $0.secondaryID == r.id }
                if let job, job.state != .done {
                    HStack { ProgressView(value: job.progress); Text(job.state.rawValue).font(.caption2) }
                    if !job.message.isEmpty { Text(job.message).font(.caption2).foregroundStyle(ZMF.muted) }
                } else {
                    Button("Extract Performance DNA") {
                        runner.enqueue(.extractPerformance, title: "\(actor.fullName) · \(r.emotion.rawValue)", target: actor.id, secondary: r.id, priority: 2)
                    }.disabled(!r.authorized)
                    if !r.authorized { Text("Mark as authorized first.").font(.caption2).foregroundStyle(.orange) }
                }
            }
        }
        .swipeActions {
            Button("Delete", role: .destructive) {
                try? FileManager.default.removeItem(at: AppPaths.references.appendingPathComponent(r.videoFileName))
                actor.performance.references.removeAll { $0.id == r.id }
            }
        }
    }
}

struct RightsView: View {
    @Binding var actor: DigitalActor
    var onDelete: () -> Void
    var body: some View {
        Form {
            Section("Permission records") {
                Toggle("Depicts a real, living person", isOn: $actor.permissions.subjectIsLiving)
                Toggle("Likeness consent recorded", isOn: $actor.permissions.likenessConsent)
                Toggle("Voice consent recorded", isOn: $actor.permissions.voiceConsent)
                Toggle("Performance reference consent recorded", isOn: $actor.permissions.performanceConsent)
                LabeledField(label: "Consent note (who, when, scope)", text: $actor.permissions.consentNote, axis: .vertical)
                Button("Stamp consent date") { actor.permissions.recordedAt = Date() }
                if let d = actor.permissions.recordedAt { Text("Recorded \(d.formatted())").font(.caption) }
                if actor.permissions.subjectIsLiving && !actor.permissions.likenessConsent {
                    Text("This actor cannot be cast until likeness consent is recorded.").font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Historical reconstruction") {
                Toggle("Fictional visual interpretation (no reliable photo exists)", isOn: $actor.isHistoricalInterpretation)
            }
            Section("Production history") {
                if actor.productionHistory.isEmpty { Text("Not cast in any production yet.").foregroundStyle(ZMF.muted) }
                ForEach(actor.productionHistory, id: \.self) { Text($0).font(.caption) }
            }
            Section { Button("Delete actor and all their references", role: .destructive, action: onDelete) }
        }
    }
}
