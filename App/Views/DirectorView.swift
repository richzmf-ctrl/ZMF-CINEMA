// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Director's console (spec §12–§16): shot list, shot inspector, versions & rollback,
// storyboards grid, and the persistent render queue.

import AVKit
import PhotosUI
import SwiftUI
import ZMFCore

struct DirectorView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @AppStorage("currentProduction") private var currentID = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            ProductionPicker(selection: $currentID).padding(.horizontal)
            if let p = store.current(currentID) {
                List {
                    Section {
                        Button { do { try director.planShots(p.id) } catch { self.error = error.localizedDescription } } label: {
                            Label(p.shots.isEmpty ? "Plan shots from screenplay" : "Re-plan shots (locked shots kept)", systemImage: "list.and.film")
                        }.disabled(p.screenplay.document.scenes.isEmpty)
                        let warnings = ContinuityEngine.warnings(p.shots)
                        if !warnings.isEmpty { DisclosureGroup("Continuity warnings (\(warnings.count))") { ForEach(Array(warnings.enumerated()), id: \.offset) { w in Text("\(w.element.code): \(w.element.note)").font(.caption) } } }
                        if let e = error { Text(e).font(.caption).foregroundStyle(.red) }
                    }
                    ForEach(Dictionary(grouping: p.shots, by: \.sceneNumber).keys.sorted(), id: \.self) { scene in
                        Section("Scene \(scene)") {
                            ForEach(p.shots.filter { $0.sceneNumber == scene }) { s in
                                NavigationLink { ShotInspectorView(productionID: p.id, shotID: s.id) } label: { ShotRow(production: p, shot: s) }
                            }
                        }
                    }
                }.scrollContentBackground(.hidden)
            } else { EmptyState(icon: "video.badge.ellipsis", title: "Choose a production", message: "Shots are planned from the screenplay.") }
        }
        .studioBackground()
        .navigationTitle("Director")
    }
}

struct ShotRow: View {
    let production: Production
    let shot: Shot
    @EnvironmentObject var store: StudioStore
    var body: some View {
        HStack(spacing: 10) {
            ShotThumb(production: production, shot: shot).frame(width: 72, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(shot.code).font(.caption.monospaced().bold())
                    if shot.locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Theme.gold) }
                    if shot.approval == .approved { Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundStyle(.green) }
                    Spacer()
                    Text(String(format: "%.1fs", shot.duration)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text("\(shot.size.rawValue) · \(shot.move.rawValue)").font(.caption2)
                Text(shot.action).lineLimit(1).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct ShotThumb: View {
    let production: Production
    let shot: Shot
    @EnvironmentObject var store: StudioStore
    var body: some View {
        Group {
            if let f = shot.pinnedVersion?.frameFile, let u = store.url(production, f), let img = UIImage(contentsOfFile: u.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                ZStack { Theme.panel; Image(systemName: shot.pinnedVersion?.clipFile != nil ? "film" : "photo").foregroundStyle(.secondary) }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct ShotInspectorView: View {
    let productionID: UUID
    let shotID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var queue: RenderQueue
    @EnvironmentObject var director: ProductionDirector
    @State private var profile: RenderProfile = .standard
    @State private var command = ""
    @State private var reply: String?
    @State private var photo: PhotosPickerItem?
    @State private var showFootage = false
    @State private var player: AVPlayer?

    var production: Production? { store.production(productionID) }
    var shot: Shot? { production?.shots.first { $0.id == shotID } }

    func edit(_ f: @escaping (inout Shot) -> Void) {
        store.update(productionID) { p in if let i = p.shots.firstIndex(where: { $0.id == shotID }) { f(&p.shots[i]) } }
    }

    var body: some View {
        Form {
            if let p = production, let s = shot {
                Section {
                    if let player { VideoPlayer(player: player).frame(height: 220) }
                    else { ShotThumb(production: p, shot: s).frame(height: 200) }
                    if let c = s.pinnedVersion?.clipFile, let u = store.url(p, c) {
                        Button("Play pinned take") { player = AVPlayer(url: u); player?.play() }
                    }
                    if let v = s.pinnedVersion { MethodLabel(text: v.method.rawValue + " · " + v.note) }
                }
                Section("Shot") {
                    LabeledContent("Code", value: s.code)
                    Picker("Size", selection: Binding(get: { s.size }, set: { v in edit { $0.size = v } })) { ForEach(ShotSize.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Picker("Camera", selection: Binding(get: { s.move }, set: { v in edit { $0.move = v } })) { ForEach(CameraMove.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Stepper(String(format: "Duration %.1f s", s.duration), value: Binding(get: { s.duration }, set: { v in edit { $0.duration = v } }), in: 1...30, step: 0.5)
                    TextField("Action", text: Binding(get: { s.action }, set: { v in edit { $0.action = v } }), axis: .vertical)
                    TextField("Generation prompt", text: Binding(get: { s.generationPrompt }, set: { v in edit { $0.generationPrompt = v } }), axis: .vertical).font(.caption)
                    TextField("Lighting", text: Binding(get: { s.lighting }, set: { v in edit { $0.lighting = v } }))
                    TextField("Costumes", text: Binding(get: { s.costumes }, set: { v in edit { $0.costumes = v } }))
                    LabeledContent("Cast", value: s.cast.joined(separator: ", "))
                    LabeledContent("Location", value: "\(s.interior ? "INT." : "EXT.") \(s.location) — \(s.timeOfDay)")
                }
                Section("Backend & performance") {
                    Picker("Backend", selection: Binding(get: { s.backend }, set: { v in edit { $0.backend = v } })) {
                        ForEach(RenderBackend.allCases, id: \.self) { b in Text(b.rawValue + (b.status == .unsupported ? " — unsupported" : "")).tag(b) }
                    }.pickerStyle(.inline).font(.caption)
                    Picker("Method", selection: Binding(get: { s.method }, set: { v in edit { $0.method = v } })) { ForEach(PerformanceMethod.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    if s.backend == .videoGeneration { Text("Backend D is unsupported on iPhone in V0.1.0 — no local video model has been verified to fit. Rendering this shot will fail with an explanation.").font(.caption).foregroundStyle(.orange) }
                }
                Section("Generate") {
                    Picker("Render profile", selection: $profile) { ForEach(RenderProfile.allCases) { Text($0.rawValue).tag($0) } }
                    Text(profile.resolutionDisclosure).font(.caption2).foregroundStyle(.secondary)
                    Button("Queue storyboard frame") { enqueue(.storyboardFrame, "Storyboard \(s.code)") }.disabled(s.locked)
                    Button("Queue end frame") { enqueue(.storyboardFrame, "Storyboard \(s.code) end") }.disabled(s.locked)
                    Button("Queue dialogue (\(s.dialogue.count) lines)") { enqueue(.dialogue, "Dialogue \(s.code)") }.disabled(s.dialogue.isEmpty)
                    Button("Queue shot render") { enqueue(.shotClip, "Render \(s.code)") }.disabled(s.locked)
                    PhotosPicker(selection: $photo, matching: .images) { Label("Import frame from Photos", systemImage: "photo") }
                    Button { showFootage = true } label: { Label("Import iPhone footage for this shot", systemImage: "video") }
                }
                Section("Approval") {
                    Picker("Status", selection: Binding(get: { s.approval }, set: { v in edit { $0.approval = v; if v == .approved { $0.locked = true } } })) {
                        Text("Pending").tag(ShotApproval.pending); Text("Approved").tag(ShotApproval.approved); Text("Rejected").tag(ShotApproval.rejected)
                    }.pickerStyle(.segmented)
                    Toggle("Shot lock (skip in batch generation)", isOn: Binding(get: { s.locked }, set: { v in edit { $0.locked = v } }))
                }
                Section("Versions (\(s.versions.count))") {
                    ForEach(s.versions.reversed()) { v in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(v.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                                Text(v.note).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if s.pinnedVersion?.id == v.id { Image(systemName: "pin.fill").foregroundStyle(Theme.gold) }
                            else { Button("Pin") { edit { $0.rollback(to: v.id) } }.font(.caption).buttonStyle(.bordered) }
                        }
                    }
                }
                Section("Continuity notes") {
                    ForEach(s.continuityNotes, id: \.self) { Text($0).font(.caption).foregroundStyle($0.hasPrefix("⚠︎") ? .orange : .primary) }
                }
                Section("Direct with words") {
                    TextField("e.g. “make this a close-up”, “add rain”, “slower”", text: $command)
                    Button("Apply") {
                        let c = command
                        Task { do { reply = try await director.command(c, production: p.id, shotID: s.id, profile: profile) } catch { reply = error.localizedDescription } }
                    }.disabled(command.isEmpty)
                    if let r = reply { Text(r).font(.caption) }
                }
            }
        }
        .navigationTitle(shot?.code ?? "Shot")
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                    do { try director.importFrame(productionID, shotID: shotID, image: img) } catch { reply = error.localizedDescription }
                }
                photo = nil
            }
        }
        .fileImporter(isPresented: $showFootage, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]) { r in
            if case .success(let u) = r { do { try director.importFootage(productionID, shotID: shotID, from: u) } catch { reply = error.localizedDescription } }
        }
    }

    func enqueue(_ kind: RenderJobKind, _ title: String) {
        queue.enqueue(RenderJob(productionID: productionID, shotID: shotID, kind: kind, title: title, profile: profile))
        reply = "Queued “\(title)”. Progress is in the Render Queue."
    }
}

// MARK: - Storyboards

struct StoryboardsView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var queue: RenderQueue
    @AppStorage("currentProduction") private var currentID = ""
    @State private var profile: RenderProfile = .quickPreview
    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 8)]

    var body: some View {
        ScrollView {
            ProductionPicker(selection: $currentID).padding(.horizontal)
            if let p = store.current(currentID) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Profile", selection: $profile) { ForEach(RenderProfile.allCases) { Text($0.rawValue).tag($0) } }
                    Button {
                        for s in p.shots where !s.locked && s.pinnedVersion?.frameFile == nil {
                            queue.enqueue(RenderJob(productionID: p.id, shotID: s.id, kind: .storyboardFrame, title: "Storyboard \(s.code)", profile: profile))
                        }
                    } label: { Label("Queue frames for all unboarded shots", systemImage: "rectangle.stack.badge.plus") }.buttonStyle(GoldButtonStyle(prominent: false))
                    Text("Frames are generated on this iPhone with Stable Diffusion 2.1 (512×512 native). Locked shots are skipped.").font(.caption2).foregroundStyle(.secondary)
                }.panel().padding(.horizontal)
                LazyVGrid(columns: cols, spacing: 8) {
                    ForEach(p.shots) { s in
                        NavigationLink { ShotInspectorView(productionID: p.id, shotID: s.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                ShotThumb(production: p, shot: s).aspectRatio(16 / 9, contentMode: .fit)
                                Text(s.code).font(.caption2.monospaced()).foregroundStyle(Theme.goldLight)
                                Text(s.action).font(.caption2).lineLimit(2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }.padding(.horizontal)
                if p.shots.isEmpty { EmptyState(icon: "rectangle.split.3x3", title: "No shots yet", message: "Plan shots in the Director's console first.") }
            }
        }
        .studioBackground()
        .navigationTitle("Storyboards")
    }
}

// MARK: - Render queue

struct RenderQueueView: View {
    @EnvironmentObject var queue: RenderQueue
    @EnvironmentObject var device: DeviceMonitor

    var body: some View {
        List {
            Section {
                Toggle("Pause queue", isOn: $queue.paused)
                Toggle("Production Mode (sustained rendering while charging)", isOn: $device.productionMode)
                if let w = queue.waitingReason { Label(w, systemImage: "hourglass").font(.caption).foregroundStyle(.orange) }
                Text("Jobs persist across app restarts. When the app is backgrounded, the current step checkpoints and iOS may continue it as a background processing task (usually while charging).").font(.caption2).foregroundStyle(.secondary)
                Button("Clear finished") { queue.clearFinished() }
            }
            ForEach(queue.jobs.reversed()) { j in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(j.title).font(.subheadline.bold())
                        Spacer()
                        Text(j.state.rawValue.capitalized).font(.caption).foregroundStyle(color(j.state))
                    }
                    if j.state == .running { ProgressView(value: j.progress).tint(Theme.gold) }
                    Text("\(j.profile.rawValue)\(j.elapsedSeconds > 0 ? String(format: " · %.0f s", j.elapsedSeconds) : "")\(j.peakMemoryMB > 0 ? " · peak \(Int(j.peakMemoryMB)) MB" : "")")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    if !j.message.isEmpty { Text(j.message).font(.caption2) }
                }
                .swipeActions {
                    if j.state == .failed || j.state == .cancelled { Button("Retry") { queue.retry(j.id) }.tint(.blue) }
                    if j.state == .queued || j.state == .running { Button("Cancel", role: .destructive) { queue.cancel(j.id) } }
                }
            }
            if queue.jobs.isEmpty { Text("No render jobs.") }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Render Queue")
    }

    func color(_ s: RenderJobState) -> Color {
        switch s { case .done: .green; case .failed: .red; case .running: Theme.gold; case .cancelled: .secondary; default: .orange }
    }
}
