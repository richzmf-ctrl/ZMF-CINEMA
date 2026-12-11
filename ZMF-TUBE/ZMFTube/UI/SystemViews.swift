import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

// MARK: - CHRONOS queue

struct QueueView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    @State private var deadline = Date().addingTimeInterval(8 * 3600)

    var pending: [ProductionJob] { store.db.jobs.filter { $0.state != .done && $0.state != .failed } }

    var estimate: Double {
        pending.reduce(0) { acc, j in acc + (store.db.settings.jobAverages[j.kind.rawValue] ?? 60) * (1 - j.progress) }
    }

    var body: some View {
        List {
            Section {
                if !runner.conditionMessage.isEmpty { Label(runner.conditionMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
                Toggle("Studio Mode (keep screen awake while producing)", isOn: $runner.studioMode)
                Picker("Production mode", selection: $store.db.settings.productionMode) {
                    ForEach(ProductionModeSetting.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text(modeDescription).font(.caption2).foregroundStyle(ZMF.muted)
                Button("Run queue now") { runner.kick() }
            } header: { Text("ZMF CHRONOS Mobile") } footer: {
                Text("Background processing uses iOS BGProcessingTask when iOS grants time (usually overnight on power). iOS may stop work at any time; each job checkpoints and resumes. Force-quitting the app stops background work — that is an iOS rule.")
            }
            Section("Deadline planner") {
                DatePicker("Finish by", selection: $deadline)
                let hours = deadline.timeIntervalSinceNow / 3600
                LabeledContent("Remaining jobs", value: "\(pending.count)")
                LabeledContent("Estimated work", value: estimate.timecode + (store.db.settings.jobAverages.isEmpty ? " (no measurements yet — default 60 s/job)" : " (measured averages)"))
                LabeledContent("Time available", value: hours > 0 ? String(format: "%.1f h", hours) : "Deadline passed")
                Text(estimate / 3600 <= max(0, hours) ? "Feasible on current measurements." : "Not feasible at current pace — reduce scope or extend the deadline. Episodes are never silently shortened.")
                    .font(.caption).foregroundStyle(estimate / 3600 <= max(0, hours) ? .green : .orange)
                let missing = store.db.productions.flatMap { $0.episodes }.flatMap { $0.shots }.filter { $0.clipFileName == nil }.count
                if missing > 0 { Text("\(missing) shots across all productions have no footage; neural generation is unavailable, so they cannot be scheduled for rendering.").font(.caption2).foregroundStyle(.orange) }
            }
            Section("Queue") {
                if store.db.jobs.isEmpty { Text("No jobs.").foregroundStyle(ZMF.muted) }
                ForEach(store.db.jobs.sorted { $0.createdAt > $1.createdAt }) { j in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(j.title).font(.footnote.bold()).lineLimit(1)
                            Spacer()
                            Text(j.state.rawValue).font(.caption2).foregroundStyle(color(j.state))
                        }
                        Text(j.kind.rawValue + " · priority \(j.priority) · attempts \(j.attempts)").font(.caption2).foregroundStyle(ZMF.muted)
                        if j.state == .running || j.state == .waiting || j.state == .queued { ProgressView(value: j.progress) }
                        if !j.message.isEmpty { Text(j.message).font(.caption2) }
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { runner.remove(j.id) }
                        if j.state == .failed { Button("Retry") { runner.retry(j.id) }.tint(.blue) }
                        if j.state == .running || j.state == .queued || j.state == .waiting { Button("Pause") { runner.pause(j.id) }.tint(.orange) }
                        if j.state == .paused { Button("Resume") { runner.resume(j.id) }.tint(.green) }
                    }
                    .contextMenu {
                        Button("Priority up") { if let i = store.db.jobs.firstIndex(where: { $0.id == j.id }) { store.db.jobs[i].priority += 1 } }
                        Button("Priority down") { if let i = store.db.jobs.firstIndex(where: { $0.id == j.id }) { store.db.jobs[i].priority -= 1 } }
                    }
                }
                if store.db.jobs.contains(where: { $0.state == .done }) { Button("Clear completed") { runner.clearFinished() } }
            }
            Section("Live Activities") {
                UnavailableNote(title: "Lock Screen progress", detail: "Live Activity progress needs a widget extension that is not part of v0.2.0. Local notifications report finished and failed jobs.", status: .incomplete)
            }
        }
        .navigationTitle("CHRONOS")
    }

    var modeDescription: String {
        switch store.db.settings.productionMode {
        case .batterySaver: return "Light work only; heavy video jobs wait for power."
        case .mobilePreview: return "Prefer quick work for reviewing ideas."
        case .balanced: return "Runs jobs whenever thermal and battery limits allow."
        case .cinematic: return "Highest quality available; still respects thermal limits."
        case .overnight: return "Waits for external power, then works through the queue."
        }
    }

    func color(_ s: JobState) -> Color {
        switch s {
        case .done: return .green
        case .failed: return .red
        case .running: return .mint
        case .waiting, .paused: return .orange
        case .queued: return ZMF.muted
        }
    }
}

// MARK: - Model manager

struct ModelManagerView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var models: ModelStore
    @State private var urlInput: [UUID: String] = [:]
    @State private var shaInput: [UUID: String] = [:]
    @State private var importTarget: UUID?
    @State private var showImporter = false

    var body: some View {
        List {
            Section {
                Text("Weights are downloaded as data only — never executable code. A model is never shown as compatible just because its file downloaded; Core ML models get a real compile-and-load test.")
                    .font(.caption).foregroundStyle(ZMF.muted)
                if store.db.settings.offlineMode { Label("Offline Production Mode is on — downloads blocked.", systemImage: "airplane").foregroundStyle(.orange) }
                if !models.statusText.isEmpty { Text(models.statusText).font(.caption) }
            }
            ForEach(ModelCategory.allCases, id: \.self) { cat in
                let items = store.db.models.filter { $0.category == cat }
                if !items.isEmpty {
                    Section(cat.rawValue) {
                        ForEach(items) { m in row(m) }
                    }
                }
            }
            Section("Add a custom model entry") {
                Button("Add Core ML model slot") {
                    var e = ModelEntry(name: "Custom Core ML model", category: .vision)
                    e.runtime = "Core ML"; e.license = "Verify before use"
                    store.db.models.append(e)
                }
            }
        }
        .navigationTitle("Model Manager")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .item, .package]) { r in
            if case .success(let u) = r, let id = importTarget { Task { await models.importFile(entryID: id, from: u) } }
        }
    }

    @ViewBuilder func row(_ m: ModelEntry) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("Capabilities: \(m.capabilities)").font(.caption2)
                Text("Runtime: \(m.runtime)").font(.caption2)
                Text("License: \(m.license)").font(.caption2)
                if !m.reference.isEmpty { Text("Source: \(m.reference)").font(.caption2).textSelection(.enabled) }
                Text(m.testNote).font(.caption2).foregroundStyle(ZMF.muted)
                if let f = m.localFileName {
                    Text("Installed: \(f) · \(m.sizeBytes.byteString)").font(.caption2)
                    if !m.sha256.isEmpty { Text("SHA-256 \(m.sha256.prefix(16))…").font(.caption2.monospaced()) }
                    Button("Re-run compatibility test") { Task { store.update(await models.compatibilityCheck(m)) } }.font(.caption)
                    Button("Remove weights", role: .destructive) { models.remove(m) }.font(.caption)
                }
                if !m.builtIn {
                    TextField("https:// direct download URL", text: Binding(get: { urlInput[m.id] ?? "" }, set: { urlInput[m.id] = $0 }))
                        .font(.caption).textInputAutocapitalization(.never).keyboardType(.URL)
                    TextField("Expected SHA-256 (optional)", text: Binding(get: { shaInput[m.id] ?? "" }, set: { shaInput[m.id] = $0 }))
                        .font(.caption).textInputAutocapitalization(.never)
                    HStack {
                        Button("Download") { Task { await models.download(entryID: m.id, from: urlInput[m.id] ?? "", expectedSHA: shaInput[m.id] ?? "") } }
                            .disabled(models.activeDownload != nil || (urlInput[m.id] ?? "").isEmpty)
                        Button("Import from Files") { importTarget = m.id; showImporter = true }
                    }.buttonStyle(.bordered).font(.caption)
                    if models.activeDownload == m.id { ProgressView() }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).font(.footnote.bold())
                HStack { StatusBadge(status: m.status); Text(m.approxSize).font(.caption2).foregroundStyle(ZMF.muted) }
            }
        }
    }
}

// MARK: - Hardware

struct HardwareView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    @State private var snap: HardwareSnapshot?

    var body: some View {
        List {
            if let s = snap {
                Section("Device") {
                    LabeledContent("Model identifier", value: s.deviceModel)
                    LabeledContent("iOS", value: s.systemVersion)
                    LabeledContent("Physical memory", value: Int64(s.physicalMemory).byteString)
                    LabeledContent("Available to this app now", value: Int64(s.appAvailableMemory).byteString)
                    LabeledContent("GPU", value: s.gpuName)
                    LabeledContent("GPU recommended working set", value: Int64(s.gpuWorkingSet).byteString)
                    LabeledContent("Metal Apple9 family (A17 Pro/A18 class)", value: s.supportsApple9 ? "Yes" : "No")
                    LabeledContent("Neural Engine", value: "Via Core ML only (not directly queryable)")
                }
                Section("Conditions") {
                    LabeledContent("Thermal", value: s.thermalText)
                    LabeledContent("Battery", value: s.batteryText)
                    LabeledContent("Low Power Mode", value: s.lowPower ? "On" : "Off")
                    LabeledContent("Free storage", value: "\(s.storageFree.byteString) of \(s.storageTotal.byteString)")
                }
            }
            Section("Benchmark") {
                Button("Run real benchmark (GPU + CPU)") { runner.enqueue(.benchmark, title: "Hardware benchmark", priority: 5) }
                if !store.db.settings.lastBenchmark.isEmpty { Text(store.db.settings.lastBenchmark).font(.caption) }
                Text("Measured numbers only. Device-specific results are not verified until you run this on your iPhone.").font(.caption2).foregroundStyle(ZMF.muted)
            }
            Section("Measured job averages") {
                if store.db.settings.jobAverages.isEmpty { Text("No completed jobs yet.").foregroundStyle(ZMF.muted) }
                ForEach(store.db.settings.jobAverages.keys.sorted(), id: \.self) { k in
                    LabeledContent(k, value: (store.db.settings.jobAverages[k] ?? 0).timecode)
                }
            }
        }
        .navigationTitle("Hardware")
        .onAppear { snap = Hardware.snapshot() }
        .refreshable { snap = Hardware.snapshot() }
    }
}

// MARK: - Storage

struct StorageView: View {
    @EnvironmentObject var store: AppStore
    @State private var sizes: [(String, Int64)] = []
    @State private var confirmClear = false

    var body: some View {
        List {
            Section("ZMF TUBE storage") {
                ForEach(sizes.indices, id: \.self) { i in LabeledContent(sizes[i].0, value: sizes[i].1.byteString) }
                LabeledContent("Limit", value: "\(Int(store.db.settings.storageLimitGB)) GB")
                Slider(value: $store.db.settings.storageLimitGB, in: 5...500, step: 5)
            }
            Section {
                Button("Clear temporary work files") {
                    try? FileManager.default.removeItem(at: AppPaths.work)
                    AppPaths.prepare()
                    refresh()
                }
                Button("Delete exported intermediates", role: .destructive) { confirmClear = true }
            }
        }
        .navigationTitle("Storage")
        .onAppear(perform: refresh)
        .confirmationDialog("Delete files in Exports (manifests, SRT, backups)? Videos in your library are kept.", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                try? FileManager.default.removeItem(at: AppPaths.exports)
                AppPaths.prepare()
                refresh()
            }
        }
    }

    func refresh() {
        let pairs: [(String, URL)] = [("Videos", AppPaths.media), ("Thumbnails & keyframes", AppPaths.thumbs), ("Audio & voices", AppPaths.audio),
                                      ("Actor Reference Vault", AppPaths.references), ("Performance DNA", AppPaths.poses),
                                      ("Exports", AppPaths.exports), ("Models", AppPaths.models), ("Temporary", AppPaths.work), ("Databases", AppPaths.data)]
        sizes = pairs.map { ($0.0, AppPaths.directorySize($0.1)) }
    }
}

// MARK: - Settings & privacy

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        Form {
            Section("Studio") {
                TextField("Studio name", text: $store.db.settings.ownerName)
                Picker("Default aspect", selection: $store.db.settings.defaultAspect) { ForEach(AspectChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            Section("Production limits") {
                Stepper("Pause below \(store.db.settings.minBatteryPercent)% battery", value: $store.db.settings.minBatteryPercent, in: 5...80, step: 5)
                Toggle("Overnight Studio requires power", isOn: $store.db.settings.overnightRequiresPower)
                Toggle("Notifications", isOn: $store.db.settings.notificationsEnabled)
            }
            Section {
                Toggle("Offline Production Mode", isOn: $store.db.settings.offlineMode)
            } footer: { Text("Blocks all network requests made by ZMF TUBE (model downloads). Every production feature with installed models keeps working.") }
            Section("About") {
                LabeledContent("Version", value: "0.2.0 — Lifesteal SMP & Virtual POV Engine")
                LabeledContent("Developer", value: "ZMF Studios")
            }
        }
        .navigationTitle("Settings")
    }
}

struct PrivacyView: View {
    @EnvironmentObject var store: AppStore
    @State private var backupURL: URL?
    @State private var confirmWipe = false

    var body: some View {
        List {
            Section {
                Toggle("Face ID for family tree, actor vault, voice lab and private videos", isOn: $store.db.settings.faceIDLock)
                Button("Lock now") { store.unlocked = false }
            } header: { Text("Protection") } footer: { Text("Data files use iOS file protection. Nothing is sent to external AI services, and there is no telemetry.") }
            Section("Internet activity log") {
                if store.db.networkLog.isEmpty { Text("No network requests have been made.").foregroundStyle(ZMF.muted) }
                ForEach(store.db.networkLog) { e in
                    VStack(alignment: .leading) {
                        Text(e.purpose).font(.caption.bold())
                        Text(e.url).font(.caption2).lineLimit(2)
                        Text("\(e.date.formatted()) · \(e.bytes.byteString) · \(e.succeeded ? "OK" : "Failed")").font(.caption2).foregroundStyle(ZMF.muted)
                    }
                }
            }
            Section("Permission records") {
                ForEach(store.actors.filter { $0.permissions.subjectIsLiving }) { a in
                    VStack(alignment: .leading) {
                        Text(a.fullName).font(.caption.bold())
                        Text("Likeness \(a.permissions.likenessConsent ? "✓" : "✗") · Voice \(a.permissions.voiceConsent ? "✓" : "✗") · Performance \(a.permissions.performanceConsent ? "✓" : "✗")").font(.caption2)
                    }
                }
                if !store.actors.contains(where: { $0.permissions.subjectIsLiving }) { Text("No actors based on living people.").foregroundStyle(ZMF.muted) }
            }
            Section("Model license inventory") {
                ForEach(store.db.models) { m in LabeledContent(m.name, value: m.license).font(.caption2) }
            }
            Section("Your data") {
                Button("Export backup (databases as JSON)") { backupURL = try? store.exportBackup() }
                Button("Delete ALL ZMF TUBE data", role: .destructive) { confirmWipe = true }
            }
        }
        .navigationTitle("Privacy & permissions")
        .sheet(item: Binding(get: { backupURL.map { IdentURL(url: $0) } }, set: { backupURL = $0?.url })) { ShareSheet(items: [$0.url]) }
        .confirmationDialog("This permanently deletes videos, actors, voices, family tree and productions on this iPhone.", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { store.deleteAllData() }
        }
    }
}

// MARK: - Diagnostics & feature status

struct FeatureStatusItem: Identifiable { let id = UUID(); let area: String; let feature: String; let status: ImplementationStatus; let note: String }

enum FeatureStatusRegistry {
    static let items: [FeatureStatusItem] = [
        .init(area: "Streaming", feature: "Home, Discover, Search, Subscriptions, Library, Shorts, Player, Channels", status: .implementedNotDeviceTested, note: "AVKit playback of local files"),
        .init(area: "Streaming", feature: "Playlists, history, watch later, likes, local comments, notifications", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Import", feature: "Photos / Files / camera import, provenance records", status: .implementedNotDeviceTested, note: "MKV/WebM/AVI stored but only playable if AVFoundation decodes them"),
        .init(area: "Import", feature: "YouTube reference links", status: .implementedNotDeviceTested, note: "Links only; no downloading or DRM bypass"),
        .init(area: "Analysis", feature: "Shot detection, Vision faces/bodies/scene labels, scene manifest", status: .implementedNotDeviceTested, note: "Histogram cut detection + Vision"),
        .init(area: "Analysis", feature: "Dialogue transcription", status: .implementedNotDeviceTested, note: "Apple Speech, on-device only"),
        .init(area: "Analysis", feature: "Speaker identification / emotion inference", status: .incomplete, note: "Not implemented"),
        .init(area: "Analysis", feature: "Series cast memory: tag characters, find them in later episodes", status: .implementedNotDeviceTested, note: "Vision feature print + colour signature of a tagged region; works on game characters; suggestions need confirmation"),
        .init(area: "Script", feature: "PDF / EPUB / text import and book → season or feature screenplay", status: .implementedNotDeviceTested, note: "Needs JARVIS (iOS 26). Scanned PDFs and DRM books are not readable"),
        .init(area: "Lifesteal SMP", feature: "On-phone Minecraft Bedrock server world with up to 10 client-less AI players and enforced Lifesteal hearts", status: .implementedNotDeviceTested, note: "ZMF Engine (Go + Dragonfly). Tested on a build computer, never on an iPhone. No mobs, redstone or Nether"),
        .init(area: "Lifesteal SMP", feature: "AI player minds: personality, memory, goals, allies, rivals, betrayals, chat", status: .implementedNotDeviceTested, note: "Apple on-device model chooses strategy one player at a time; rule-based instincts otherwise"),
        .init(area: "Lifesteal SMP", feature: "Admin-only live POV stream and up to 6 POV recordings to video", status: .experimental, note: "SceneKit/Metal, flat-coloured blocks, 848×480; frame rate is measured, not guaranteed"),
        .init(area: "Lifesteal SMP", feature: "Several SMP worlds: create, rename, end, delete", status: .implementedNotDeviceTested, note: "One world runs at a time"),
        .init(area: "Lifesteal SMP", feature: "Minecraft-style viewer: textures, plants, water, HUD, resource-pack import", status: .experimental, note: "Drawn by ZMF TUBE; built-in textures are originals. Pack import not tested against Mojang's pack"),
        .init(area: "Isolated House", feature: "Reality-competition season simulator with voiced Confession Room and episode scripts", status: .implementedNotDeviceTested, note: "Outcomes decided when played. Produces script, shot list and voice lines — no generated video"),
        .init(area: "Lifesteal SMP", feature: "Running while the app is in the background", status: .restrictedByIOS, note: "The season is saved and stopped, then resumed when you return"),
        .init(area: "Lifesteal SMP", feature: "AI voices/commentary, automatic multi-POV editing, creator upload schedules", status: .incomplete, note: "Not implemented; cut POVs together in the Video editor"),
        .init(area: "JARVIS", feature: "On-device LLM with 15 departments and production memory", status: .implementedNotDeviceTested, note: "Apple Foundation Models, iOS 26 + Apple Intelligence"),
        .init(area: "JARVIS", feature: "llama.cpp / MLX model choice and benchmarking", status: .missingModel, note: "Runtime not bundled"),
        .init(area: "Identity", feature: "GEDCOM import, casting browser, 3 separate databases", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Identity", feature: "Custom characters without WorldFamilyTree", status: .implementedNotDeviceTested, note: "Relationships, casting, locks, actor-from-character"),
        .init(area: "Identity", feature: "Appearance DNA references + Actor Reference Vault", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Identity", feature: "AI headshot generation", status: .missingModel, note: "No image model integrated"),
        .init(area: "Identity", feature: "Performance DNA pose extraction", status: .implementedNotDeviceTested, note: "Vision body pose; not training"),
        .init(area: "Voice", feature: "System voice + Personal Voice dialogue rendering", status: .implementedNotDeviceTested, note: "Labeled as synthesis, not cloning"),
        .init(area: "Voice", feature: "Reference-audio voice cloning", status: .missingModel, note: "No verified iOS runtime"),
        .init(area: "Video", feature: "Neural text/image/video-to-video generation", status: .missingModel, note: "Wan 2.1 1.3B exceeds iPhone budget without an unverified port"),
        .init(area: "Video", feature: "Lip synchronization", status: .missingModel, note: ""),
        .init(area: "Video", feature: "Character consistency checks on generated clips", status: .missingModel, note: "Depends on video generation"),
        .init(area: "Editing", feature: "Episode assembly, dialogue mix, music bed, MP4 export, SRT", status: .implementedNotDeviceTested, note: "AVFoundation"),
        .init(area: "Editing", feature: "Non-destructive timeline: trim, split, reorder", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Editing", feature: "Transitions, colour correction, burned-in subtitles", status: .incomplete, note: ""),
        .init(area: "Scheduling", feature: "Persistent queue, checkpoints, thermal/battery/storage guards", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Scheduling", feature: "BGProcessingTask background production", status: .implementedNotDeviceTested, note: "iOS decides when it runs"),
        .init(area: "Scheduling", feature: "BGContinuedProcessingTask / background GPU", status: .restrictedByIOS, note: "Needs entitlement; not used"),
        .init(area: "Scheduling", feature: "Live Activities", status: .incomplete, note: "Needs widget extension"),
        .init(area: "Creators", feature: "10-creator launch pack, creator profiles, idea planning", status: .implementedNotDeviceTested, note: "Portraits/banners not generated"),
        .init(area: "Creators", feature: "Autonomous creator video production", status: .missingModel, note: "Blocked by video generation; never fakes uploads"),
        .init(area: "Release", feature: "Private/scheduled releases, premieres, episode collections", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Release", feature: "External YouTube publishing", status: .incomplete, note: "Use Share Sheet"),
        .init(area: "Models", feature: "Model Manager: download, SHA-256, Files import, Core ML load test", status: .implementedNotDeviceTested, note: ""),
        .init(area: "Privacy", feature: "Face ID lock, file protection, network log, backup, deletion", status: .implementedNotDeviceTested, note: "")
    ]
}

struct DiagnosticsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            Section("Environment") {
                LabeledContent("JARVIS", value: Jarvis.availabilityDescription)
                LabeledContent("Videos", value: "\(store.db.videos.count)")
                LabeledContent("Actors / characters / people", value: "\(store.actors.count) / \(store.characters.count) / \(store.genealogy.count)")
                LabeledContent("Jobs failed", value: "\(store.db.jobs.filter { $0.state == .failed }.count)")
            }
            ForEach(Array(Set(FeatureStatusRegistry.items.map { $0.area })).sorted(), id: \.self) { area in
                Section(area) {
                    ForEach(FeatureStatusRegistry.items.filter { $0.area == area }) { f in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.feature).font(.footnote)
                            StatusBadge(status: f.status)
                            if !f.note.isEmpty { Text(f.note).font(.caption2).foregroundStyle(ZMF.muted) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Diagnostics")
    }
}

// MARK: - Release calendar

struct ReleaseCalendarView: View {
    @EnvironmentObject var store: AppStore
    var scheduled: [VideoItem] { store.db.videos.filter { $0.visibility == .scheduled }.sorted { ($0.releaseDate ?? .distantFuture) < ($1.releaseDate ?? .distantFuture) } }
    var privateVids: [VideoItem] { store.db.videos.filter { $0.visibility == .privateVideo && $0.origin != .reference } }
    var body: some View {
        List {
            Section("Scheduled & premieres") {
                if scheduled.isEmpty { Text("Nothing scheduled.").foregroundStyle(ZMF.muted) }
                ForEach(scheduled) { v in
                    VStack(alignment: .leading) {
                        Text(v.title).font(.footnote.bold())
                        DatePicker("Release", selection: Binding(get: { v.releaseDate ?? Date() }, set: { d in var x = v; x.releaseDate = d; store.update(x) }))
                            .font(.caption)
                        Text(v.isReleased ? "Released" : "Upcoming").font(.caption2).foregroundStyle(v.isReleased ? Color.green : ZMF.red)
                    }
                }
            }
            Section("Private — ready to schedule") {
                ForEach(privateVids) { v in
                    HStack {
                        Text(v.title).font(.footnote).lineLimit(1)
                        Spacer()
                        Button("Schedule") { var x = v; x.visibility = .scheduled; x.releaseDate = Date().addingTimeInterval(86400); store.update(x) }.font(.caption)
                        Button("Publish") { var x = v; x.visibility = .published; x.releaseDate = Date(); store.update(x) }.font(.caption)
                    }.buttonStyle(.bordered)
                }
            }
        }
        .navigationTitle("Release calendar")
    }
}

// MARK: - Locations

struct LocationStudioView: View {
    @EnvironmentObject var store: AppStore
    @State private var newName = ""
    var body: some View {
        List {
            Section {
                HStack {
                    TextField("New location", text: $newName)
                    Button("Add") { store.db.locations.append(LocationEntry(name: newName)); newName = "" }.disabled(newName.isEmpty)
                }
            }
            ForEach(store.db.locations) { l in
                NavigationLink { LocationEditor(locationID: l.id) } label: {
                    HStack {
                        FileImage(url: AppPaths.reference(l.referenceImages.first)).frame(width: 60, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading) { Text(l.name).bold(); Text(l.kind).font(.caption).foregroundStyle(ZMF.muted) }
                        if l.locked { Image(systemName: "lock.fill").font(.caption) }
                    }
                }
            }.onDelete { store.db.locations.remove(atOffsets: $0) }
        }
        .navigationTitle("Location Studio")
    }
}

struct LocationEditor: View {
    @EnvironmentObject var store: AppStore
    let locationID: UUID
    @State private var items: [PhotosPickerItem] = []
    var binding: Binding<LocationEntry> { Binding(get: { store.location(locationID) ?? LocationEntry(name: "Deleted") }, set: { store.update($0) }) }
    var body: some View {
        let l = binding.wrappedValue
        Form {
            Section("Identity") {
                Text("Location ID: \(l.id.uuidString.prefix(8))").font(.caption2.monospaced())
                TextField("Name", text: binding.name)
                TextField("Type", text: binding.kind)
                Toggle("Lock approved design", isOn: binding.locked)
            }
            Section("Production design") {
                LabeledField(label: "Architecture", text: binding.architecture, axis: .vertical)
                LabeledField(label: "Layout", text: binding.layout, axis: .vertical)
                LabeledField(label: "Materials", text: binding.materials)
                LabeledField(label: "Lighting", text: binding.lighting)
                LabeledField(label: "Colour palette", text: binding.palette)
                JarvisButton(title: "Design this location with JARVIS") {
                    let r = try await Jarvis.ask("Design a realistic, filmable live-action set for '\(l.name)' (\(l.kind)). Give architecture, layout, materials, lighting and a colour palette, one line each.", department: .productionDesigner)
                    var x = binding.wrappedValue
                    if x.architecture.isEmpty { x.architecture = r } else { x.history.append(r) }
                    binding.wrappedValue = x
                }
            }.disabled(l.locked)
            Section("Reference images") {
                PhotosPicker(selection: $items, maxSelectionCount: 10, matching: .images) { Label("Add reference photos", systemImage: "photo.badge.plus") }
                ScrollView(.horizontal) {
                    HStack { ForEach(l.referenceImages, id: \.self) { FileImage(url: AppPaths.reference($0)).frame(width: 120, height: 80).clipShape(RoundedRectangle(cornerRadius: 8)) } }
                }
            }
            Section("Associated characters") {
                ForEach(store.characters) { c in
                    Toggle(c.name, isOn: Binding(get: { l.characterIDs.contains(c.id) }, set: { on in
                        var x = binding.wrappedValue
                        if on { x.characterIDs.append(c.id) } else { x.characterIDs.removeAll { $0 == c.id } }
                        binding.wrappedValue = x
                    }))
                }
            }
            Section("3D spatial reference") {
                UnavailableNote(title: "RealityKit set previews", detail: "Not in v0.2.0. Any future 3D previews will be labeled as 3D renders, never as neural video.", status: .incomplete)
            }
        }
        .navigationTitle(l.name)
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            Task {
                var x = binding.wrappedValue
                for it in picked {
                    if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d),
                       let n = MediaImporter.saveJPEG(img, folder: AppPaths.references) { x.referenceImages.append(n) }
                }
                binding.wrappedValue = x
                items = []
            }
        }
    }
}

// MARK: - Voice Lab

struct VoiceLabView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var voice: VoiceEngine
    @State private var text = "Welcome to ZMF TUBE. This voice is rendered entirely on this iPhone."
    @State private var selected: String?
    @State private var rendered: String?
    @State private var busy = false

    var body: some View {
        List {
            Section {
                Text("Voice Lab uses Apple's on-device speech synthesis. It is clearly labeled as synthesis — it is not voice cloning.").font(.caption).foregroundStyle(ZMF.muted)
                TextField("Text", text: $text, axis: .vertical).lineLimit(2...6)
                Picker("Voice", selection: $selected) {
                    Text("Default").tag(String?.none)
                    ForEach(VoiceEngine.englishVoices, id: \.identifier) { v in Text(VoiceEngine.describe(v)).tag(Optional(v.identifier)) }
                }
                HStack {
                    Button("Speak") { var d = VoiceDNA(); d.voiceIdentifier = selected; voice.preview(text, voice: d) }
                    Button {
                        busy = true
                        Task {
                            var d = VoiceDNA(); d.voiceIdentifier = selected
                            if let r = try? await SpeechFileRenderer.renderLine(text, voice: d) { rendered = r.0; voice.play(AppPaths.audio.appendingPathComponent(r.0)) }
                            busy = false
                        }
                    } label: { HStack { if busy { ProgressView() }; Text("Render to file") } }
                }.buttonStyle(.bordered)
                if let rendered { Text("Rendered \(rendered)").font(.caption2) }
            } header: { Text("Speech synthesis") }
            Section("Apple Personal Voice") {
                Button("Request access") { voice.requestPersonalVoice() }
                Text("Status: \(voice.personalVoiceStatus) · \(VoiceEngine.personalVoices.count) personal voices available").font(.caption)
            }
            Section("Actor voices") {
                ForEach(store.actors) { a in
                    NavigationLink { ActorDetailView(actorID: a.id) } label: {
                        VStack(alignment: .leading) {
                            Text(a.fullName).font(.footnote.bold())
                            Text("\(a.voice.kind.rawValue) · \(a.voice.samples.count) samples").font(.caption2).foregroundStyle(ZMF.muted)
                        }
                    }
                }
            }
            Section("Cloning, dubbing & cleanup") {
                UnavailableNote(title: "Reference-audio cloning", detail: "No cloning model runs on iPhone in v0.2.0. Authorized samples are stored for when one is integrated.")
                UnavailableNote(title: "Speaker separation, audio cleanup, ADR", detail: "Not implemented in v0.2.0.", status: .incomplete)
            }
        }
        .navigationTitle("Voice Lab")
    }
}

// MARK: - Creator Studio

struct CreatorStudioView: View {
    @EnvironmentObject var store: AppStore
    @State private var newName = ""
    var creators: [Channel] { store.db.channels.filter { $0.isAICreator } }
    var body: some View {
        List {
            Section {
                Text("Original fictional AI YouTubers. They plan and script videos with JARVIS; a video only appears on their channel when real footage has been produced and exported — never as a fake upload.")
                    .font(.caption).foregroundStyle(ZMF.muted)
                HStack {
                    TextField("New creator channel name", text: $newName)
                    Button("Create") {
                        var c = Channel(name: newName, handle: "@" + newName.lowercased().replacingOccurrences(of: " ", with: ""))
                        c.isAICreator = true
                        c.memory = ["Fictional creator persona. Not a real person."]
                        store.db.channels.append(c)
                        newName = ""
                    }.disabled(newName.isEmpty)
                }
            }
            Section("Creators (\(creators.count))") {
                ForEach(creators) { c in
                    NavigationLink { CreatorDetailView(channelID: c.id) } label: { ChannelRow(channel: c) }
                }
            }
            Section("Shared creator calendar") {
                ForEach(creators) { c in
                    let last = store.db.videos.filter { $0.channelID == c.id }.map { $0.createdAt }.max()
                    let next = (last ?? c.createdAt).addingTimeInterval(Double(c.uploadEveryDays) * 86400)
                    LabeledContent(c.name, value: "Next planned: \(next.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                }
                Text("Plans are targets only. MyStreet productions take priority over creator content when the queue is busy.").font(.caption2).foregroundStyle(ZMF.muted)
            }
        }
        .navigationTitle("Creator Studio")
    }
}

struct CreatorDetailView: View {
    @EnvironmentObject var store: AppStore
    let channelID: UUID
    @State private var newGoal = ""
    var binding: Binding<Channel> { Binding(get: { store.channel(channelID) ?? Channel(name: "Deleted", handle: "") }, set: { store.update($0) }) }

    var body: some View {
        let c = binding.wrappedValue
        Form {
            Section("Profile") {
                HStack { InitialsAvatar(name: c.name, hex: c.colorHex, size: 60); VStack(alignment: .leading) { Text(c.name).bold(); Text(c.portraitGenerated ? "Generated portrait" : "Placeholder avatar — portrait not generated").font(.caption2).foregroundStyle(ZMF.muted) } }
                TextField("Channel name", text: binding.name)
                TextField("Handle", text: binding.handle)
                LabeledField(label: "Biography", text: binding.bio, axis: .vertical)
                LabeledField(label: "Personality", text: binding.personality, axis: .vertical)
                Stepper("Upload target: every \(c.uploadEveryDays) days", value: binding.uploadEveryDays, in: 1...60)
            }
            Section("Identity") {
                Picker("Digital actor", selection: binding.actorID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.actors.filter { $0.castingEligible }) { a in Text(a.fullName).tag(Optional(a.id)) }
                }
                Picker("Character persona", selection: binding.characterID) {
                    Text("None").tag(UUID?.none)
                    ForEach(store.characters) { ch in Text(ch.name).tag(Optional(ch.id)) }
                }
                Text("A WorldFamilyTree actor may portray this fictional creator; simulated activity is never attributed to the real person.").font(.caption2).foregroundStyle(ZMF.muted)
            }
            Section("Weighted interests") {
                ForEach(binding.interests) { $i in
                    VStack(alignment: .leading) {
                        Picker("Category", selection: $i.category) { ForEach(ContentCategory.allCases) { Text($0.rawValue).tag($0) } }.font(.caption)
                        Slider(value: $i.weight, in: 0...1)
                    }
                }.onDelete { idx in var x = binding.wrappedValue; x.interests.remove(atOffsets: idx); binding.wrappedValue = x }
                Button("Add interest") { var x = binding.wrappedValue; x.interests.append(WeightedInterest(category: .dailyVlogs, weight: 0.2)); binding.wrappedValue = x }
            }
            Section("Goals & friendships") {
                ForEach(c.goals, id: \.self) { Text($0).font(.caption) }
                HStack { TextField("New goal", text: $newGoal); Button("Add") { var x = binding.wrappedValue; x.goals.append(newGoal); binding.wrappedValue = x; newGoal = "" }.disabled(newGoal.isEmpty) }
                ForEach(store.db.channels.filter { $0.isAICreator && $0.id != channelID }) { o in
                    Toggle(o.name, isOn: Binding(get: { c.friendIDs.contains(o.id) }, set: { on in
                        var x = binding.wrappedValue
                        if on { x.friendIDs.append(o.id) } else { x.friendIDs.removeAll { $0 == o.id } }
                        binding.wrappedValue = x
                    })).font(.caption)
                }
            }
            Section("Video ideas") {
                ForEach(c.ideas, id: \.self) { idea in
                    VStack(alignment: .leading) {
                        Text(idea).font(.caption)
                        Button("Turn into a production") {
                            var p = Production(title: String(idea.prefix(60)))
                            p.kind = .creatorVideo
                            p.channelID = c.id
                            p.style = .vlog
                            p.aspect = .portrait
                            p.bible = "Creator: \(c.name). \(c.personality)"
                            p.episodes = [Episode(title: String(idea.prefix(60)))]
                            store.db.productions.append(p)
                        }.font(.caption2)
                    }
                }
                JarvisButton(title: "Brainstorm 5 ideas") {
                    let interests = c.interests.sorted { $0.weight > $1.weight }.map { "\($0.category.rawValue) (\(Int($0.weight * 100))%)" }.joined(separator: ", ")
                    let r = try await Jarvis.ask("You are planning videos for the fictional creator \(c.name). Personality: \(c.personality). Interests: \(interests). Previous ideas: \(c.ideas.suffix(10).joined(separator: "; ")). Suggest 5 new original video ideas, one per line, no numbering.", department: .executiveProducer, memory: c.memory)
                    let lines = r.split(separator: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-•* 0123456789.")) }.filter { $0.count > 8 }
                    var x = binding.wrappedValue
                    x.ideas.append(contentsOf: lines.prefix(5))
                    binding.wrappedValue = x
                }
            }
            Section("Creator memory") {
                ForEach(c.memory, id: \.self) { Text($0).font(.caption2) }
            }
        }
        .navigationTitle(c.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
