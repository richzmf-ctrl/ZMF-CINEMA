// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Create a new production (spec §6): format, creation mode A–F, metadata, and source.

import SwiftUI
import ZMFCore

struct CreateProductionView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @EnvironmentObject var nav: Navigator
    @AppStorage("currentProduction") private var currentID = ""
    @State private var title = ""
    @State private var genre = "Drama"
    @State private var format: ProductionFormat = .shortFilm
    @State private var mode: CreationMode = .prompt
    @State private var prompt = ""
    @State private var pasted = ""
    @State private var runtime = 8.0
    @State private var aspect: AspectRatio = .widescreen
    @State private var style = "Cinematic, naturalistic lighting, shallow depth of field"
    @State private var preset: AdaptationPreset = .feature
    @State private var rights = false
    @State private var imported: ImportedDocument?
    @State private var showImporter = false
    @State private var error: String?
    @State private var createdID: UUID?

    var needsDocument: Bool { mode == .book || mode == .screenplay }

    var body: some View {
        Form {
            Section("Production") {
                TextField("Title", text: $title)
                Picker("Format", selection: $format) { ForEach(ProductionFormat.allCases) { Text($0.rawValue).tag($0) } }
                    .onChange(of: format) { _, f in runtime = f.defaultRuntimeMinutes; if f == .microdrama { aspect = .vertical } }
                TextField("Genre", text: $genre)
                Picker("Aspect ratio", selection: $aspect) { ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) } }
                VStack(alignment: .leading) {
                    Text("Assembled runtime target: \(String(format: "%.1f", runtime)) min")
                    Slider(value: $runtime, in: 0.5...Production.maxRuntimeMinutes, step: 0.5).tint(Theme.gold)
                    Text("V0.1.0 assembles up to 45 minutes. Each shot is rendered separately (typically 3–12 s).").font(.caption2).foregroundStyle(.secondary)
                }
                TextField("Visual style", text: $style, axis: .vertical)
            }
            Section("Creation mode") {
                Picker("Mode", selection: $mode) { ForEach(CreationMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.inline).labelsHidden()
                Text(modeHelp).font(.caption).foregroundStyle(.secondary)
            }
            if mode == .prompt || mode == .autonomous || mode == .hybrid || mode == .footage {
                Section("Story prompt") { TextField("A lighthouse keeper receives a letter from her younger self…", text: $prompt, axis: .vertical).lineLimit(3...8) }
            }
            if needsDocument {
                Section(mode == .book ? "Book" : "Screenplay") {
                    Button { showImporter = true } label: { Label(imported == nil ? "Import PDF · EPUB · DOCX · TXT · Fountain · FDX" : "Replace document", systemImage: "doc.badge.plus") }
                    if let d = imported {
                        Text(d.kind == .book ? "\(d.title): \(d.chapters.count) chapters, \(d.chapters.reduce(0) { $0 + $1.wordCount }) words" : "\(d.title): \(FountainParser.parse(d.fountain ?? "").scenes.count) scenes")
                            .font(.caption)
                    }
                    TextField("…or paste text here", text: $pasted, axis: .vertical).lineLimit(3...10)
                    if mode == .book { Picker("Adaptation preset", selection: $preset) { ForEach(AdaptationPreset.allCases) { Text($0.rawValue).tag($0) } } }
                    Toggle("I hold the adaptation rights needed for any distribution of this material", isOn: $rights)
                }
            }
            Section {
                Button { create() } label: { Label("Create production", systemImage: "film.fill") }.buttonStyle(GoldButtonStyle())
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty && prompt.isEmpty && imported == nil && pasted.isEmpty)
                if let e = error { Text(e).foregroundStyle(.red).font(.caption) }
            }.listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Create")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: DocumentTypes.all) { r in
            switch r {
            case .success(let url): do { imported = try director.importDocument(url); if title.isEmpty { title = imported?.title ?? "" } } catch { self.error = error.localizedDescription }
            case .failure(let e): error = e.localizedDescription
            }
        }
        .navigationDestination(item: $createdID) { id in ProductionDetailView(productionID: id) }
    }

    var modeHelp: String {
        switch mode {
        case .book: "Chapter-aware adaptation: J.A.R.V.I.S. reads one chapter at a time, builds a story bible, then writes every act."
        case .prompt: "J.A.R.V.I.S. outlines and writes an original screenplay from your prompt."
        case .screenplay: "Import or paste a screenplay; characters, props, locations and shots are extracted automatically."
        case .footage: "Bring your own iPhone footage; shots use live-action transformation."
        case .hybrid: "Your recorded performances plus digital co-stars and generated environments."
        case .autonomous: "GREENLIGHT runs the full 17-step pipeline, pausing only for casting, consent or failures."
        }
    }

    func create() {
        error = nil
        if needsDocument && imported == nil && pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error = "Import or paste the source document."; return }
        if mode == .book && !rights { error = "Confirm you hold adaptation rights (or that the work is yours / public domain)."; return }
        var p = Production(title: title.isEmpty ? "Untitled" : title, format: format, mode: mode)
        p.genre = genre; p.sourcePrompt = prompt; p.runtimeTargetMinutes = runtime; p.aspectRatio = aspect; p.visualStyle = style
        p.adaptationRightsConfirmed = rights; p.adaptationPreset = mode == .book ? preset : nil
        p.clampRuntime()
        if mode == .autonomous { p.pipeline.autoApprove = true }
        store.save(p)
        var doc = imported
        if doc == nil && !pasted.isEmpty { doc = DocumentImporter.fromPlainText(pasted, title: p.title) }
        if let d = doc { do { try director.attachImport(d, to: p.id) } catch { self.error = error.localizedDescription } }
        currentID = p.id.uuidString
        createdID = p.id
        if mode == .autonomous { director.greenlight(p.id, profile: .standard) }
    }
}
