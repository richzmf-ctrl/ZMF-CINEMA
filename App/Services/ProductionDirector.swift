// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// J.A.R.V.I.S. orchestration on the device: executes every department task (writing,
// breakdown, casting, storyboards, dialogue, rendering, assembly, export) and runs the
// 17-step GREENLIGHT PRODUCTION pipeline with approval gates (spec §21).

import AVFoundation
import Foundation
import PDFKit
import UIKit
import ZMFCore

enum DirectorError: LocalizedError {
    case missing(String), paused(String)
    var errorDescription: String? { switch self { case .missing(let s): s; case .paused(let s): s } }
}

@MainActor
final class ProductionDirector: ObservableObject {
    static let shared = ProductionDirector()
    private weak var store: StudioStore?
    @Published var greenlightRunning: Set<UUID> = []
    @Published var activity: [UUID: String] = [:]
    @Published var approvalRequest: [UUID: PipelineStep] = [:]
    private var approvals: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var greenlightTasks: [UUID: Task<Void, Never>] = [:]

    func attach(store: StudioStore) { self.store = store }

    var llm: MLXTextGenerator? { ModelManager.shared.activeLanguageModel.map { MLXTextGenerator(model: $0) } }

    private func prod(_ id: UUID) throws -> Production {
        guard let p = store?.production(id) else { throw DirectorError.missing("Production not found.") }
        return p
    }
    private func save(_ p: Production) { store?.save(p) }
    private var actors: [ActorProfile] { store?.actors ?? [] }
    private func say(_ id: UUID, _ text: String, _ dept: Department) {
        activity[id] = "\(dept.rawValue): \(text)"
        store?.jarvis.messages.append(JarvisMessage(role: "jarvis", department: dept.rawValue, text: text, productionID: id))
        store?.saveJarvis()
    }

    func memoryEstimate(for job: RenderJob) -> Double {
        switch job.kind {
        case .storyboardFrame, .lookReference: ModelManager.shared.imageModel?.peakMemoryMB ?? 1500
        case .dialogue, .voiceConditioning: ModelManager.shared.voiceModel?.peakMemoryMB ?? 300
        case .shotClip, .liveActionComposite: 600
        case .sceneAssembly, .finalCut: 700
        }
    }

    // MARK: - Import (Book Adaptation Studio)

    func importDocument(_ url: URL) throws -> ImportedDocument {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(url: url) else { throw ImportError.malformed("Unreadable PDF") }
            var pages: [String] = []
            for i in 0..<doc.pageCount { if let s = doc.page(at: i)?.string { pages.append(s) } }
            let text = pages.joined(separator: "\n\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ImportError.empty }
            return DocumentImporter.fromPlainText(text, title: url.deletingPathExtension().lastPathComponent)
        }
        return try DocumentImporter.importFile(at: url)
    }

    func attachImport(_ doc: ImportedDocument, to id: UUID) throws {
        var p = try prod(id)
        if let f = doc.fountain {
            p.screenplay.revise(f, note: "Imported \(doc.title)")
            p.mode = .screenplay
        } else {
            p.storyBible = StoryBibleBuilder.build(title: doc.title, chapters: doc.chapters)
            p.mode = .book
        }
        refreshBreakdown(&p)
        save(p)
    }

    // MARK: - Breakdown (runs after every screenplay change)

    func refreshBreakdown(_ p: inout Production) {
        let doc = p.screenplay.document
        p.characters = CharacterExtractor.extract(from: doc, existing: p.characters)
        p.casting = CastingDirector.reconcile(characters: p.characters, assignments: p.casting)
        p.props = BreakdownExtractor.props(doc)
        p.locations = BreakdownExtractor.locations(doc)
        // Episodes for episodic formats: split scenes evenly into ~22-minute episodes.
        if p.format.isEpisodic, !doc.scenes.isEmpty {
            let perEpisode = max(1, Int(Double(doc.scenes.count) / max(1, (doc.estimatedMinutes / 22).rounded(.up))))
            p.episodes = stride(from: 0, to: doc.scenes.count, by: perEpisode).enumerated().map { i, s in
                var e = Episode(number: i + 1, title: "Episode \(i + 1)")
                e.sceneNumbers = doc.scenes[s..<min(s + perEpisode, doc.scenes.count)].map(\.number)
                return e
            }
        }
    }

    func updateScreenplay(_ id: UUID, text: String, note: String) {
        guard var p = store?.production(id) else { return }
        p.screenplay.revise(text, note: note)
        refreshBreakdown(&p)
        if !p.shots.isEmpty { p.shots = ShotPlanner.plan(production: p, actors: actors) }
        save(p)
    }

    // MARK: - Writing

    func writeScreenplay(_ id: UUID) async throws {
        guard let gen = llm else { throw ScreenwritingError.noModel }
        var p = try prod(id)
        let writer = Screenwriter(llm: gen)
        let outline: StoryOutline
        if let bible = p.storyBible, p.mode == .book {
            say(id, "Analysing \(bible.chapters.count) chapters one at a time.", .adaptationDirector)
            p = try await analyzeBook(id)
            let preset = p.adaptationPreset ?? .feature
            outline = try await writer.adaptationOutline(bible: p.storyBible!, preset: preset, format: p.format, minutes: p.runtimeTargetMinutes)
        } else {
            say(id, "Outlining an original \(p.format.rawValue.lowercased()).", .screenwriter)
            outline = try await writer.outline(premise: p.sourcePrompt.isEmpty ? p.synopsis : p.sourcePrompt, format: p.format, genre: p.genre, minutes: p.runtimeTargetMinutes)
        }
        p = try prod(id)
        if p.title.isEmpty || p.title == "Untitled" { p.title = outline.title }
        if p.synopsis.isEmpty { p.synopsis = outline.logline }
        save(p)
        let script = try await writer.writeScreenplay(outline: outline, style: p.visualStyle, copyright: p.copyright) { i, n, heading in
            await MainActor.run { self.say(id, "Writing scene \(min(i + 1, n)) of \(n): \(heading)", .screenwriter) }
        }
        updateScreenplay(id, text: script, note: "J.A.R.V.I.S. draft (\(gen.modelName))")
        say(id, "Screenplay complete: \(outline.scenes.count) scenes.", .scriptSupervisor)
    }

    func analyzeBook(_ id: UUID) async throws -> Production {
        guard let gen = llm else { throw ScreenwritingError.noModel }
        var p = try prod(id)
        guard var bible = p.storyBible else { throw DirectorError.missing("No book imported.") }
        let writer = Screenwriter(llm: gen)
        for ch in bible.chapters {
            if bible.notes.first(where: { $0.index == ch.index })?.analyzedByLLM == true { continue }   // checkpoint
            try Task.checkCancellation()
            say(id, "Reading \(ch.title) (\(ch.wordCount) words).", .adaptationDirector)
            guard let a = try await writer.analyze(chapter: ch, bookTitle: bible.sourceTitle) else { continue }
            var n = bible.notes.first(where: { $0.index == ch.index }) ?? ChapterNotes(index: ch.index, title: ch.title)
            n.summary = a.summary; n.events = a.events ?? []; n.locations = a.locations ?? []; n.objects = a.objects ?? []
            n.dialogueReferences = a.quotes ?? []; n.emotionalBeat = a.emotion ?? ""; n.twists = a.twists ?? []; n.analyzedByLLM = true
            if let i = bible.notes.firstIndex(where: { $0.index == ch.index }) { bible.notes[i] = n } else { bible.notes.append(n) }
            for name in a.characters ?? [] where !bible.characters.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                var c = BibleCharacter(name: name); c.chapters = [ch.index]; bible.characters.append(c)
            }
            for r in a.relationships ?? [] { if let first = r.components(separatedBy: " — ").first, let i = bible.characters.firstIndex(where: { first.contains($0.name) }), !bible.characters[i].relationships.contains(r) { bible.characters[i].relationships.append(r) } }
            bible.locations = Array(Set(bible.locations + (a.locations ?? []))).sorted()
            bible.objects = Array(Set(bible.objects + (a.objects ?? []))).sorted()
            bible.timeline += (a.events ?? []).map { "Ch \(ch.index + 1): \($0)" }
            p.storyBible = bible
            save(p)   // checkpoint after every chapter
        }
        return p
    }

    // MARK: - Shots & storyboards

    func planShots(_ id: UUID) throws {
        var p = try prod(id)
        p.shots = ShotPlanner.plan(production: p, actors: actors)
        if p.mode == .footage || p.mode == .hybrid {
            for i in p.shots.indices where p.shots[i].sourceFootageFile != nil { p.shots[i].backend = p.mode == .hybrid ? .hybrid : .liveAction; p.shots[i].method = .recorded }
        }
        save(p)
    }

    func generateFrame(_ id: UUID, shotID: UUID, end: Bool, profile: RenderProfile, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let model = ModelManager.shared.imageModel else { throw ImageGenError.noModel }
        var p = try prod(id)
        guard let si = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let shot = p.shots[si]
        // Continuity: img2img from the previous approved frame in the same scene when available.
        var startImage: CGImage?
        if end, let f = shot.pinnedVersion?.frameFile, let u = store?.url(p, f) { startImage = UIImage(contentsOfFile: u.path)?.cgImage }
        else if si > 0, p.shots[si - 1].sceneNumber == shot.sceneNumber, let f = p.shots[si - 1].pinnedVersion?.frameFile, let u = store?.url(p, f), shot.size == p.shots[si - 1].size {
            startImage = UIImage(contentsOfFile: u.path)?.cgImage
        }
        let prompt = end ? shot.generationPrompt + ", moments later, " + (shot.dialogue.isEmpty ? "action completes" : "mid-sentence") : shot.generationPrompt
        let seed = UInt32(truncatingIfNeeded: abs(shot.code.hashValue)) &+ UInt32(shot.versions.count)
        let img = try await ImageGenService.shared.generate(prompt: prompt, profile: profile, seed: seed, startImage: startImage, strength: end ? 0.45 : 0.6,
                                                           modelDir: ModelManager.installDirectory(for: model), progress: progress)
        let name = "media/\(shot.code)-\(end ? "end" : "start")-\(UUID().uuidString.prefix(6)).png"
        guard let png = img.pngData() else { throw ImageGenError.failed }
        try AppPaths.write(png, to: AppPaths.production(id).appendingPathComponent(name))
        p = try prod(id)
        guard let j = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        if end, var v = p.shots[j].pinnedVersion, let vi = p.shots[j].versions.firstIndex(where: { $0.id == v.id }) {
            v.endFrameFile = name; p.shots[j].versions[vi] = v
        } else {
            var v = ShotVersion(method: p.shots[j].method, backend: .imageGeneration, note: "Storyboard frame · SD 2.1 · \(profile.rawValue)")
            v.frameFile = name; v.seed = seed
            if let prev = p.shots[j].pinnedVersion { v.audioFile = prev.audioFile }
            p.shots[j].addVersion(v)
        }
        save(p)
    }

    func importFrame(_ id: UUID, shotID: UUID, image: UIImage) throws {
        var p = try prod(id)
        guard let j = p.shots.firstIndex(where: { $0.id == shotID }), let png = image.pngData() else { return }
        let name = "media/\(p.shots[j].code)-import-\(UUID().uuidString.prefix(6)).png"
        try AppPaths.write(png, to: AppPaths.production(id).appendingPathComponent(name))
        var v = ShotVersion(method: .imageBased, backend: .imageToMotion, note: "Imported reference frame")
        v.frameFile = name
        p.shots[j].addVersion(v)
        save(p)
    }

    func importFootage(_ id: UUID, shotID: UUID, from url: URL) throws {
        var p = try prod(id)
        guard let j = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let name = "media/\(p.shots[j].code)-footage-\(UUID().uuidString.prefix(6)).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension)"
        let dest = AppPaths.production(id).appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: url, to: dest)
        p.shots[j].sourceFootageFile = name
        p.shots[j].backend = p.mode == .hybrid ? .hybrid : .liveAction
        p.shots[j].method = .recorded
        save(p)
    }

    func generateLookReference(_ id: UUID, characterID: UUID, profile: RenderProfile, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let model = ModelManager.shared.imageModel else { throw ImageGenError.noModel }
        let p = try prod(id)
        guard let role = p.characters.first(where: { $0.id == characterID }) else { return }
        let actor = p.assignment(for: role.id).flatMap { a in actors.first { $0.id == a.actorID } }
        if let a = actor, !a.consent.allowsAppearance { throw DirectorError.paused("\(a.name) has not granted appearance consent.") }
        let prompt = "character reference portrait of \(role.name.capitalized), \(actor?.identityPrompt ?? role.description), wardrobe: \(role.wardrobe.isEmpty ? "period-appropriate" : role.wardrobe), \(p.visualStyle), neutral background, studio lighting"
        let img = try await ImageGenService.shared.generate(prompt: prompt, profile: profile, seed: 42, modelDir: ModelManager.installDirectory(for: model), progress: progress)
        guard let png = img.pngData() else { return }
        try AppPaths.write(png, to: AppPaths.production(id).appendingPathComponent("media/look-\(role.name.replacingOccurrences(of: " ", with: "_")).png"))
    }

    // MARK: - Dialogue

    func generateDialogue(_ id: UUID, shotID: UUID, controls: DeliveryControls = .init(), progress: @escaping @Sendable (Double) -> Void) async throws {
        var p = try prod(id)
        guard let j = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let shot = p.shots[j]
        guard !shot.dialogue.isEmpty else { return }
        let modelDir = ModelManager.shared.voiceModel.map { ModelManager.installDirectory(for: $0) }
        var mixParts: [(samples: [Float], offset: Int, gain: Float)] = []
        var cursor = 0
        let rate = 48000
        for (k, line) in shot.dialogue.enumerated() {
            try Task.checkCancellation()
            let actor = CastingDirector.actor(for: line.character, in: p, actors: actors)
            if let role = p.character(named: line.character), let a = p.assignment(for: role.id), a.locked, actor == nil {
                throw DirectorError.paused("Locked casting for \(line.character) points to a missing actor.")
            }
            var c = controls
            if let par = line.parenthetical?.lowercased() {
                if par.contains("whisper") { c.whisper = true }
                if par.contains("shout") || par.contains("yell") { c.shout = true }
                c.emotion = par.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            }
            let out = AppPaths.production(id).appendingPathComponent("media/\(shot.code)-line\(k + 1).wav")
            let r = try await VoiceEngine.shared.speak(line.text, actor: actor, controls: c, modelDir: modelDir, to: out, seed: UInt64(k + 1))
            p.shots[j].dialogue[k].audioFile = "media/\(shot.code)-line\(k + 1).wav"
            p.shots[j].dialogue[k].engine = r.engine
            p.shots[j].dialogue[k].durationSeconds = r.duration
            if let w = WAV.decode(try Data(contentsOf: out)) {
                let y = w.sampleRate == rate ? w.samples : AudioDSP.resampleLinear(w.samples, from: w.sampleRate, to: rate)
                mixParts.append((y, cursor, 1)); cursor += y.count
            }
            progress(Double(k + 1) / Double(shot.dialogue.count))
        }
        let mix = AudioDSP.mix(mixParts)
        let file = "media/\(shot.code)-dialogue.wav"
        try Assembler.writeWAV(mix, rate: rate, to: AppPaths.production(id).appendingPathComponent(file))
        p.shots[j].duration = max(p.shots[j].duration, Double(mix.count) / Double(rate) + 0.5)
        if var v = p.shots[j].pinnedVersion, let vi = p.shots[j].versions.firstIndex(where: { $0.id == v.id }) {
            v.audioFile = file; p.shots[j].versions[vi] = v
        } else {
            var v = ShotVersion(method: p.shots[j].method, backend: p.shots[j].backend, note: "Dialogue only"); v.audioFile = file
            p.shots[j].addVersion(v)
        }
        save(p)
    }

    // MARK: - Shot rendering

    func renderShot(_ id: UUID, shotID: UUID, profile: RenderProfile, progress: @escaping @Sendable (Double) -> Void) async throws {
        var p = try prod(id)
        guard let j = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        let shot = p.shots[j]
        let base = AppPaths.production(id)
        let size = RenderEngine.outputSize(profile: profile, aspect: p.aspectRatio)
        var dialogue: [(samples: [Float], rate: Int, offset: Double)] = []
        if let a = shot.pinnedVersion?.audioFile, let d = try? Data(contentsOf: base.appendingPathComponent(a)), let w = WAV.decode(d) {
            dialogue.append((w.samples, w.sampleRate, 0))
        }
        let out = "media/\(shot.code)-v\(shot.versions.count + 1)-\(UUID().uuidString.prefix(4)).mov"
        var req = ShotRenderRequest(shot: shot, output: base.appendingPathComponent(out), size: size, startFrame: nil, endFrame: nil,
                                    dialogueText: shot.dialogue.map(\.text).joined(separator: " "), dialogueAudio: dialogue)
        req.grade = ColorGrade(rawValue: UserDefaults.standard.string(forKey: "grade-\(id)") ?? "") ?? .none
        let method: PerformanceMethod
        switch shot.backend {
        case .videoGeneration:
            throw RenderError.unsupportedBackend("Backend D (local video generation) is unsupported on iPhone in V0.1.0. Choose image-to-motion, live-action or hybrid.")
        case .liveAction, .hybrid:
            guard let f = shot.sourceFootageFile else { throw RenderError.noFootage }
            req.footage = base.appendingPathComponent(f)
            if let bgFile = shot.pinnedVersion?.frameFile { req.background = UIImage(contentsOfFile: base.appendingPathComponent(bgFile).path)?.cgImage }
            if shot.backend == .hybrid, let coName = shot.cast.dropFirst().first, let actor = CastingDirector.actor(for: coName, in: p, actors: actors),
               actor.consent.allowsAppearance, let ref = actor.references.first(where: { $0.kind == .fullBody }) ?? actor.references.first, !ref.isVideo,
               let img = UIImage(contentsOfFile: AppPaths.actor(actor.id).appendingPathComponent(ref.fileName).path)?.cgImage {
                req.coStar = img
            }
            try await RenderEngine.renderLiveAction(req, progress: progress)
            method = shot.backend == .hybrid ? .hybridComposite : .recorded
        default:
            guard let f = shot.pinnedVersion?.frameFile, let img = UIImage(contentsOfFile: base.appendingPathComponent(f).path)?.cgImage else { throw RenderError.noFrame }
            req.startFrame = profile.upscale ? RenderEngine.upscale(img, factor: 2) : img
            if let e = shot.pinnedVersion?.endFrameFile { req.endFrame = UIImage(contentsOfFile: base.appendingPathComponent(e).path)?.cgImage.map { profile.upscale ? RenderEngine.upscale($0, factor: 2) : $0 } }
            for name in shot.cast {
                if let a = CastingDirector.actor(for: name, in: p, actors: actors), !a.consent.allowsAppearance {
                    throw DirectorError.paused("\(a.name) has not granted appearance consent — shot \(shot.code) paused.")
                }
            }
            try await RenderEngine.renderImageToMotion(req) { progress($0) }
            method = shot.cast.isEmpty ? .imageBased : (shot.dialogue.isEmpty ? .imageBased : .avatar)
        }
        p = try prod(id)
        guard let k = p.shots.firstIndex(where: { $0.id == shotID }) else { return }
        var v = ShotVersion(method: method, backend: shot.backend, note: "\(profile.rawValue) · \(Int(size.width))×\(Int(size.height)) · \(shot.backend == .imageToMotion ? "procedural motion" : "composited")")
        v.clipFile = out
        v.frameFile = shot.pinnedVersion?.frameFile
        v.endFrameFile = shot.pinnedVersion?.endFrameFile
        v.audioFile = shot.pinnedVersion?.audioFile
        p.shots[k].addVersion(v)
        p.shots[k].method = method
        save(p)
    }

    // MARK: - Sound

    func generateScore(_ id: UUID, mood: ScoreMood, seconds: Double) throws -> String {
        let samples = ProceduralAudio.score(mood: mood, seconds: max(10, min(seconds, 600)), sampleRate: 44100, seed: UInt64(abs(id.hashValue) % 10_000))
        let name = "media/score-\(mood.rawValue.lowercased()).wav"
        try Assembler.writeWAV(samples, rate: 44100, to: AppPaths.production(id).appendingPathComponent(name))
        return name
    }

    func generateAmbience(_ id: UUID, kind: ProceduralAudio.Ambience, seconds: Double) throws -> String {
        let samples = ProceduralAudio.ambience(kind, seconds: max(5, min(seconds, 120)))
        let name = "media/ambience-\(kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")).wav"
        try Assembler.writeWAV(samples, rate: 44100, to: AppPaths.production(id).appendingPathComponent(name))
        return name
    }

    static func moodFor(genre: String) -> ScoreMood {
        let g = genre.lowercased()
        for m in ScoreMood.allCases where g.contains(m.rawValue.lowercased()) { return m }
        if g.contains("thriller") || g.contains("mystery") { return .suspense }
        if g.contains("christmas") { return .holiday }
        if g.contains("drama") { return .emotional }
        return .emotional
    }

    // MARK: - Assembly & export

    func assemble(_ id: UUID, approvedOnly: Bool) throws {
        var p = try prod(id)
        let total = p.shots.reduce(0) { $0 + $1.duration }
        let score = try generateScore(id, mood: ProductionDirector.moodFor(genre: p.genre), seconds: total + 4)
        let amb = try generateAmbience(id, kind: .roomTone, seconds: 30)
        p.timeline = Assembler.buildTimeline(for: p, approvedOnly: approvedOnly, scoreFile: score, ambienceFile: amb)
        save(p)
    }

    func exportFinalCut(_ id: UUID, settings: ExportSettings, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var p = try prod(id)
        if p.timeline.track(.video)?.clips.isEmpty ?? true { try assemble(id, approvedOnly: false); p = try prod(id) }
        let safe = p.title.replacingOccurrences(of: "/", with: "-")
        let out = AppPaths.exports.appendingPathComponent("\(safe) — Final Cut.\(settings.container == .mp4 ? "mp4" : "mov")")
        try await Assembler.export(p.timeline, base: AppPaths.production(id), settings: settings, to: out, progress: progress)
        p = try prod(id)
        p.finalCutPath = out.lastPathComponent
        p.status = .finalCut
        save(p)
        return out
    }

    // MARK: - Queue executor

    func execute(_ job: RenderJob, progress: @escaping @Sendable (Double) -> Void) async throws {
        switch job.kind {
        case .storyboardFrame: if let s = job.shotID { try await generateFrame(job.productionID, shotID: s, end: job.title.contains("end"), profile: job.profile, progress: progress) }
        case .lookReference: if let s = job.shotID { try await generateLookReference(job.productionID, characterID: s, profile: job.profile, progress: progress) }
        case .dialogue: if let s = job.shotID { try await generateDialogue(job.productionID, shotID: s, progress: progress) }
        case .shotClip, .liveActionComposite: if let s = job.shotID { try await renderShot(job.productionID, shotID: s, profile: job.profile, progress: progress) }
        case .sceneAssembly: try assemble(job.productionID, approvedOnly: false)
        case .finalCut:
            var s = ExportSettings()
            s.resolution = job.profile == .quickPreview ? .p720 : (job.profile == .hybridLiveAction ? .uhd : .p1080)
            if let p = store?.production(job.productionID) { s.aspect = p.aspectRatio }
            _ = try await exportFinalCut(job.productionID, settings: s, progress: progress)
        case .voiceConditioning: break
        }
    }

    // MARK: - GREENLIGHT PRODUCTION

    func approve(_ id: UUID, _ ok: Bool) { approvals[id]?.resume(returning: ok); approvals[id] = nil; approvalRequest[id] = nil }

    private func gate(_ id: UUID, _ step: PipelineStep) async -> Bool {
        guard let p = store?.production(id), !p.pipeline.autoApprove else { return true }
        approvalRequest[id] = step
        return await withCheckedContinuation { c in approvals[id] = c }
    }

    func stopGreenlight(_ id: UUID) { greenlightTasks[id]?.cancel(); approve(id, false) }

    func greenlight(_ id: UUID, profile: RenderProfile) {
        guard greenlightTasks[id] == nil else { return }
        greenlightRunning.insert(id)
        greenlightTasks[id] = Task {
            defer { greenlightRunning.remove(id); greenlightTasks[id] = nil; activity[id] = nil }
            while !Task.isCancelled, let p = store?.production(id), let step = p.pipeline.nextStep {
                mark(id, step, .running)
                say(id, step.title + "…", step.department)
                do {
                    let result = try await runStep(id, step, profile: profile)
                    if case .pause(let why) = result { mark(id, step, .paused, why); say(id, "Paused: \(why)", .executiveProducer); return }
                    if case .skip(let why) = result { mark(id, step, .skipped, why); continue }
                    if !(await gate(id, step)) { mark(id, step, .awaitingApproval, "Not approved yet"); return }
                    mark(id, step, .done)
                } catch is CancellationError {
                    mark(id, step, .paused, "Stopped"); return
                } catch {
                    mark(id, step, .failed, error.localizedDescription); say(id, "Failed: \(error.localizedDescription)", step.department); return
                }
            }
            say(id, "That's a wrap. The Final Cut is in ZMF+.", .executiveProducer)
        }
    }

    func resetStep(_ id: UUID, _ step: PipelineStep) { store?.update(id) { $0.pipeline.set(step, .pending, "Reset") } }

    private func mark(_ id: UUID, _ s: PipelineStep, _ st: StepStatus, _ msg: String = "") { store?.update(id) { $0.pipeline.set(s, st, msg) } }

    enum StepResult { case ok, skip(String), pause(String) }

    private func runStep(_ id: UUID, _ step: PipelineStep, profile: RenderProfile) async throws -> StepResult {
        let p = try prod(id)
        switch step {
        case .analyzeStory:
            if p.storyBible != nil && p.mode == .book { if llm == nil { return .pause("Install a language model to analyse the book.") }; _ = try await analyzeBook(id); return .ok }
            if !p.screenplay.fountain.isEmpty { return .skip("Screenplay supplied") }
            if p.sourcePrompt.isEmpty && p.synopsis.isEmpty { return .pause("Enter a story prompt, import a book or a screenplay.") }
            return .ok
        case .productionBible:
            if p.storyBible == nil { var q = p; q.storyBible = StoryBibleBuilder.build(title: p.title, chapters: [Chapter(index: 0, title: "Premise", text: p.sourcePrompt + "\n" + p.synopsis)]); save(q) }
            return .ok
        case .writeScreenplay:
            if !p.screenplay.fountain.isEmpty { return .skip("Screenplay already written") }
            if llm == nil { return .pause("Install a language model in Model Center to write the screenplay.") }
            try await writeScreenplay(id); return .ok
        case .extractCharacters:
            var q = p; refreshBreakdown(&q); save(q)
            return q.characters.isEmpty ? .pause("No characters found in the screenplay.") : .ok
        case .identifyUncast:
            let uncast = CastingDirector.uncast(p).filter { $0.category != .background }
            return uncast.isEmpty ? .ok : .pause("Uncast roles: \(uncast.map(\.name).joined(separator: ", ")). Assign actors in Casting (or mark them as system-voice roles) to continue.")
        case .applyCasting:
            for a in p.casting { if let actor = actors.first(where: { $0.id == a.actorID }), !actor.consent.isActive { return .pause("\(actor.name)'s consent is not active.") } }
            return .ok
        case .lookReferences:
            guard ModelManager.shared.imageModel != nil else { return .skip("No image model installed — imported frames will be used") }
            for c in p.characters where c.category == .main {
                _ = await RenderQueue.shared.run(RenderJob(productionID: id, shotID: c.id, kind: .lookReference, title: "Look: \(c.name)", profile: profile))
            }
            return .ok
        case .shotLists:
            try planShots(id); return .ok
        case .storyboards:
            if p.shots.isEmpty { try planShots(id) }
            guard ModelManager.shared.imageModel != nil else {
                let missing = try prod(id).shots.filter { $0.pinnedVersion?.frameFile == nil && $0.sourceFootageFile == nil }
                return missing.isEmpty ? .ok : .pause("Install Stable Diffusion or import frames for \(missing.count) shots.")
            }
            for s in try prod(id).shots where s.pinnedVersion?.frameFile == nil && !s.locked {
                let j = await RenderQueue.shared.run(RenderJob(productionID: id, shotID: s.id, kind: .storyboardFrame, title: "Storyboard \(s.code)", profile: profile))
                if j.state == .failed { return .pause("Storyboard \(s.code) failed: \(j.message)") }
            }
            return .ok
        case .dialogue:
            for s in try prod(id).shots where !s.dialogue.isEmpty && !s.locked && s.dialogue.contains(where: { $0.audioFile == nil }) {
                let j = await RenderQueue.shared.run(RenderJob(productionID: id, shotID: s.id, kind: .dialogue, title: "Dialogue \(s.code)", profile: profile))
                if j.state == .failed { return .pause("Dialogue \(s.code) failed: \(j.message)") }
            }
            return .ok
        case .renderShots:
            for s in try prod(id).shots where !s.locked && s.pinnedVersion?.clipFile == nil {
                if s.backend == .videoGeneration { return .pause("\(s.code) uses unsupported Backend D. Switch its backend.") }
                let j = await RenderQueue.shared.run(RenderJob(productionID: id, shotID: s.id, kind: .shotClip, title: "Render \(s.code)", profile: profile))
                if j.state == .failed { return .pause("Shot \(s.code) failed: \(j.message)") }
            }
            return .ok
        case .continuity:
            var q = try prod(id)
            ContinuityEngine.annotate(&q.shots, production: q, actors: actors); save(q)
            let w = ContinuityEngine.warnings(q.shots)
            if !w.isEmpty { say(id, "\(w.count) continuity notes flagged for review.", .continuitySupervisor) }
            return .ok
        case .assembleScenes, .assembleProduction:
            try assemble(id, approvedOnly: false); return .ok
        case .mixAudio:
            return .ok   // dialogue/score/ambience levels set in the timeline mix by assemble()
        case .qualityCheck:
            let q = try prod(id)
            let missingClips = q.shots.filter { $0.pinnedVersion?.clipFile == nil }
            if !missingClips.isEmpty { return .pause("\(missingClips.count) shots have no rendered clip.") }
            let runtime = q.timeline.duration / 60
            if runtime > Production.maxRuntimeMinutes { return .pause(String(format: "Runtime %.1f min exceeds the 45-minute V0.1.0 limit.", runtime)) }
            return .ok
        case .exportFinalCut:
            let j = await RenderQueue.shared.run(RenderJob(productionID: id, shotID: nil, kind: .finalCut, title: "Final Cut", profile: profile))
            if j.state == .failed { return .pause("Export failed: \(j.message)") }
            store?.update(id) { $0.finalCutApproved = true }
            return .ok
        }
    }

    // MARK: - Natural-language commands (J.A.R.V.I.S. console)

    func command(_ text: String, production id: UUID, shotID: UUID?, profile: RenderProfile) async throws -> String {
        let cmd = ProductionCommand.parse(text)
        var p = try prod(id)
        let idx = shotID.flatMap { sid in p.shots.firstIndex { $0.id == sid } }
        switch cmd {
        case .regenerateShot:
            guard let i = idx else { return "Select a shot first." }
            RenderQueue.shared.enqueue(RenderJob(productionID: id, shotID: p.shots[i].id, kind: .storyboardFrame, title: "Regenerate \(p.shots[i].code)", profile: profile))
            RenderQueue.shared.enqueue(RenderJob(productionID: id, shotID: p.shots[i].id, kind: .shotClip, title: "Re-render \(p.shots[i].code)", profile: profile))
            return "Queued a new take of \(p.shots[i].code). Previous versions are kept for rollback."
        case .changeCameraAngle:
            guard let i = idx else { return "Select a shot first." }
            let sizes = ShotSize.allCases; let s = p.shots[i].size
            p.shots[i].size = sizes[(sizes.firstIndex(of: s)! + 1) % sizes.count]
            p.shots[i].generationPrompt = p.shots[i].generationPrompt.replacingOccurrences(of: s.rawValue.lowercased(), with: p.shots[i].size.rawValue.lowercased())
            save(p); return "\(p.shots[i].code) is now a \(p.shots[i].size.rawValue)."
        case .changeLighting:
            guard let i = idx else { return "Select a shot first." }
            p.shots[i].lighting = "dramatic chiaroscuro, single hard key light, deep shadows"
            p.shots[i].generationPrompt += ", dramatic chiaroscuro lighting"
            save(p); return "Lighting changed for \(p.shots[i].code). Regenerate to see it."
        case .moreRealistic:
            guard let i = idx else { return "Select a shot first." }
            p.shots[i].generationPrompt += ", photorealistic, natural skin texture, real film grain"
            save(p); return "Prompt updated for realism. Note: output is a still-based render, not live-action footage."
        case .approveScene:
            guard let i = idx else { return "Select a shot first." }
            let scene = p.shots[i].sceneNumber
            for k in p.shots.indices where p.shots[k].sceneNumber == scene { p.shots[k].approval = .approved; p.shots[k].locked = true }
            save(p); return "Scene \(scene) approved and locked."
        case .preserveExceptSelected:
            for k in p.shots.indices where p.shots[k].id != shotID { p.shots[k].locked = true }
            save(p); return "Locked every shot except the selected one."
        case .continueProduction:
            greenlight(id, profile: profile); return "Continuing GREENLIGHT PRODUCTION."
        case .replaceActor:
            return "Open Casting to choose the replacement; locked shots keep their approved takes."
        case .moreEmotional, .rewriteDialogue:
            guard let gen = llm else { return ScreenwritingError.noModel.localizedDescription }
            guard let i = idx else { return "Select a shot first." }
            let doc = p.screenplay.document
            guard let scene = doc.scenes.first(where: { $0.number == p.shots[i].sceneNumber }) else { return "Scene not found." }
            let sceneText = FountainParser.format(ScreenplayDocument(titlePage: [:], elements: [ScreenplayElement(.sceneHeading, scene.heading.raw)] + scene.elements, scenes: []), numberScenes: false)
            let revised = try await Screenwriter(llm: gen).revise(scene: sceneText, instruction: text)
            let full = p.screenplay.fountain.replacingOccurrences(of: sceneText.trimmingCharacters(in: .whitespacesAndNewlines), with: revised)
            if full == p.screenplay.fountain { return "Revision ready but could not be spliced automatically:\n\n\(revised)" }
            updateScreenplay(id, text: full, note: "Revision: \(text)")
            return "Scene \(scene.number) revised. Unlocked shots were re-planned; locked shots were preserved."
        case .unknown:
            guard let gen = llm else { return "I can run production commands offline; free-form chat needs a language model from Model Center." }
            let memory = (store?.jarvis.projectNotes[id] ?? []).suffix(10).joined(separator: "\n")
            let context = "Production: \(p.title) (\(p.format.rawValue), \(p.genre)). Synopsis: \(p.synopsis). Scenes: \(p.screenplay.document.scenes.count). Shots: \(p.shots.count). Cast: \(p.characters.prefix(8).map(\.name).joined(separator: ", ")).\nProject memory:\n\(memory)"
            let reply = try await gen.generate(system: Department.executiveProducer.systemPrompt, prompt: context + "\n\nUser: " + text, maxTokens: 400, temperature: 0.6)
            return JSONExtraction.stripThinking(reply)
        }
    }
}
