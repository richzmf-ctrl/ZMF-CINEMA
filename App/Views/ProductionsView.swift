// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct ProductionsView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var nav: Navigator
    var body: some View {
        List {
            if store.productions.isEmpty {
                EmptyState(icon: "film", title: "No productions yet", message: "Create a production from a prompt, a book or a screenplay.").listRowBackground(Color.clear)
            }
            ForEach(store.productions) { p in
                NavigationLink { ProductionDetailView(productionID: p.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.title).font(.headline)
                        Text("\(p.format.rawValue) · \(p.genre) · \(p.status.rawValue)").font(.caption).foregroundStyle(.secondary)
                        ProgressView(value: p.pipeline.progress).tint(Theme.gold)
                    }
                }.listRowBackground(Theme.panel.opacity(0.7))
            }
            .onDelete { idx in idx.map { store.productions[$0] }.forEach(store.delete) }
        }
        .scrollContentBackground(.hidden)
        .studioBackground()
        .navigationTitle("Productions")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { nav.open(.create) } label: { Image(systemName: "plus") }.accessibilityLabel("New production") } }
    }
}

struct ProductionDetailView: View {
    let productionID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @AppStorage("currentProduction") private var currentID = ""
    @State private var tab = 0

    var body: some View {
        Group {
            if let p = store.production(productionID) {
                VStack(spacing: 0) {
                    Picker("Section", selection: $tab) {
                        Text("Greenlight").tag(0); Text("Script").tag(1); Text("Breakdown").tag(2); Text("Bible").tag(3); Text("Details").tag(4)
                    }.pickerStyle(.segmented).padding(.horizontal)
                    switch tab {
                    case 0: GreenlightView(productionID: p.id)
                    case 1: ScreenplayEditorView(productionID: p.id)
                    case 2: BreakdownView(production: p)
                    case 3: StoryBibleView(production: p)
                    default: ProductionSettingsForm(productionID: p.id)
                    }
                }
                .navigationTitle(p.title)
                .onAppear { currentID = p.id.uuidString }
            } else {
                EmptyState(icon: "questionmark.folder", title: "Missing", message: "This production was deleted.")
            }
        }
        .studioBackground()
    }
}

struct GreenlightView: View {
    let productionID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @AppStorage("renderProfile") private var profileRaw = RenderProfile.standard.rawValue

    var body: some View {
        let p = store.production(productionID)!
        let running = director.greenlightRunning.contains(productionID)
        ScrollView {
            VStack(spacing: 14) {
                Picker("Render profile", selection: $profileRaw) { ForEach(RenderProfile.allCases) { Text($0.rawValue).tag($0.rawValue) } }.pickerStyle(.menu)
                Text((RenderProfile(rawValue: profileRaw) ?? .standard).summary + "\n" + (RenderProfile(rawValue: profileRaw) ?? .standard).resolutionDisclosure)
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Toggle("Automatic approval of supported steps", isOn: Binding(get: { p.pipeline.autoApprove }, set: { v in store.update(productionID) { $0.pipeline.autoApprove = v } }))
                    .tint(Theme.gold).panel()
                if let step = director.approvalRequest[productionID] {
                    VStack(spacing: 8) {
                        Text("Approve: \(step.title)?").font(.headline)
                        Text("Review the results, then approve to continue.").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Approve & continue") { director.approve(productionID, true) }.buttonStyle(GoldButtonStyle())
                            Button("Hold") { director.approve(productionID, false) }.buttonStyle(GoldButtonStyle(prominent: false))
                        }
                    }.panel()
                }
                Button {
                    if running { director.stopGreenlight(productionID) } else { director.greenlight(productionID, profile: RenderProfile(rawValue: profileRaw) ?? .standard) }
                } label: {
                    Label(running ? "STOP PRODUCTION" : "GREENLIGHT PRODUCTION", systemImage: running ? "stop.fill" : "film.fill").font(Theme.title(18))
                }.buttonStyle(GoldButtonStyle())
                if let a = director.activity[productionID] { Text(a).font(.caption).foregroundStyle(Theme.goldLight).frame(maxWidth: .infinity, alignment: .leading) }
                ProgressView(value: p.pipeline.progress).tint(Theme.gold)
                VStack(spacing: 0) {
                    ForEach(PipelineStep.allCases) { s in
                        let r = p.pipeline.record(s)
                        HStack(alignment: .top) {
                            Image(systemName: icon(r.status)).foregroundStyle(color(r.status)).frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.rawValue). \(s.title)").font(.subheadline)
                                Text(s.department.rawValue + (r.message.isEmpty ? "" : " — " + r.message)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if r.status == .done || r.status == .failed || r.status == .skipped || r.status == .paused || r.status == .awaitingApproval {
                                Button { director.resetStep(productionID, s) } label: { Image(systemName: "arrow.counterclockwise") }.accessibilityLabel("Redo \(s.title)")
                            }
                        }.padding(.vertical, 6)
                        Divider().overlay(Theme.gold.opacity(0.15))
                    }
                }.panel()
            }.padding()
        }
    }
    func icon(_ s: StepStatus) -> String {
        switch s { case .pending: "circle"; case .running: "hourglass"; case .awaitingApproval: "hand.raised"; case .done: "checkmark.circle.fill"
        case .paused: "pause.circle"; case .failed: "xmark.octagon.fill"; case .skipped: "arrow.uturn.right.circle" }
    }
    func color(_ s: StepStatus) -> Color {
        switch s { case .done: .green; case .failed: .red; case .paused, .awaitingApproval: .orange; case .running: Theme.gold; default: .secondary }
    }
}

struct ScreenplayEditorView: View {
    let productionID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @State private var text = ""
    @State private var dirty = false
    @State private var showRevisions = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let p = store.production(productionID)
        VStack(spacing: 8) {
            HStack {
                Button { insert("\n\nINT. LOCATION - DAY\n\n") } label: { Text("Scene") }
                Button { insert("\n\nCHARACTER\n") } label: { Text("Cue") }
                Button { insert("(beat)\n") } label: { Text("Paren") }
                Button { insert("\n\nCUT TO:\n") } label: { Text("Trans.") }
                Spacer()
                Button { showRevisions = true } label: { Image(systemName: "clock.arrow.circlepath") }.accessibilityLabel("Revision history")
                Button("Save") { save() }.disabled(!dirty).bold()
            }.font(.caption.weight(.semibold)).padding(.horizontal)
            TextEditor(text: $text)
                .font(.system(.footnote, design: .monospaced))
                .scrollContentBackground(.hidden)
                .background(Theme.black.opacity(0.7))
                .onChange(of: text) { _, _ in dirty = text != (store.production(productionID)?.screenplay.fountain ?? "") }
                .accessibilityLabel("Screenplay in Fountain format")
            if let p {
                let doc = FountainParser.parse(text)
                Text("\(doc.scenes.count) scenes · ~\(String(format: "%.1f", doc.estimatedMinutes)) min · \(p.characters.count) characters · \(p.screenplay.revisions.count) revisions")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if text.isEmpty {
                Button { Task { busy = true; defer { busy = false }; do { try await director.writeScreenplay(productionID); text = store.production(productionID)?.screenplay.fountain ?? "" } catch { self.error = error.localizedDescription } } } label: {
                    Label(busy ? "J.A.R.V.I.S. is writing…" : "Write complete screenplay with J.A.R.V.I.S.", systemImage: "pencil.and.scribble")
                }.buttonStyle(GoldButtonStyle()).disabled(busy).padding(.horizontal)
            }
            if let e = error { Text(e).font(.caption).foregroundStyle(.red) }
        }
        .onAppear { text = p?.screenplay.fountain ?? "" }
        .sheet(isPresented: $showRevisions) { RevisionsView(productionID: productionID) { restored in text = restored; dirty = true } }
    }
    func insert(_ s: String) { text += s }
    func save() { director.updateScreenplay(productionID, text: text, note: "Manual edit"); dirty = false }
}

struct RevisionsView: View {
    let productionID: UUID
    let restore: (String) -> Void
    @EnvironmentObject var store: StudioStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List(Array((store.production(productionID)?.screenplay.revisions ?? []).reversed())) { r in
                Button { restore(r.fountain); dismiss() } label: {
                    VStack(alignment: .leading) { Text(r.note).font(.subheadline); Text(r.date.formatted()).font(.caption).foregroundStyle(.secondary) }
                }
            }.navigationTitle("Revision history").toolbar { Button("Close") { dismiss() } }
        }
    }
}

struct BreakdownView: View {
    let production: Production
    var body: some View {
        let doc = production.screenplay.document
        List {
            Section("Characters (\(production.characters.count))") {
                ForEach(production.characters) { c in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(c.name).font(.subheadline.bold())
                            Text("\(c.category.rawValue) · \(c.speaking ? "\(c.lineCount) lines" : "non-speaking") · scenes \(c.sceneNumbers.map(String.init).joined(separator: ","))").font(.caption2).foregroundStyle(.secondary)
                            if !c.aliases.isEmpty { Text("Aliases: " + c.aliases.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if production.assignment(for: c.id) != nil { Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.green) }
                    }
                }
            }
            Section("Locations (\(production.locations.count))") { ForEach(production.locations, id: \.self) { Text($0) } }
            Section("Props (\(production.props.count))") { ForEach(production.props, id: \.self) { Text($0) } }
            Section("Production schedule") {
                ForEach(BreakdownExtractor.schedule(doc)) { d in
                    VStack(alignment: .leading) {
                        Text("Day \(d.day): \(d.location) · \(d.timeOfDay)").font(.subheadline)
                        Text("Scenes \(d.scenes.map(String.init).joined(separator: ", ")) · \(d.cast.joined(separator: ", ")) · \(String(format: "%.1f", d.estimatedMinutes)) min").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if !production.episodes.isEmpty {
                Section("Episodes") { ForEach(production.episodes) { e in Text("S\(e.season)E\(e.number) · \(e.title) · scenes \(e.sceneNumbers.first ?? 0)–\(e.sceneNumbers.last ?? 0)") } }
            }
        }.scrollContentBackground(.hidden)
    }
}

struct StoryBibleView: View {
    let production: Production
    @State private var query = ""
    var body: some View {
        if let b = production.storyBible {
            List {
                Section { TextField("Search the book", text: $query).textInputAutocapitalization(.never) }
                if !query.isEmpty {
                    Section("Results") { ForEach(Array(b.search(query).enumerated()), id: \.offset) { _, h in VStack(alignment: .leading) { Text("Chapter \(h.chapter + 1)").font(.caption.bold()); Text(h.excerpt).font(.caption) } } }
                }
                Section("Characters") { ForEach(b.characters) { c in VStack(alignment: .leading) { Text(c.name).bold(); Text("\(c.mentions) mentions · chapters \(c.chapters.prefix(12).map { String($0 + 1) }.joined(separator: ","))").font(.caption2).foregroundStyle(.secondary); ForEach(c.relationships, id: \.self) { Text($0).font(.caption2) } } } }
                Section("Chapters (\(b.chapters.count))") {
                    ForEach(b.notes) { n in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.title).font(.subheadline.bold())
                            Text(n.summary.isEmpty ? "Not analysed yet" : n.summary).font(.caption)
                            if !n.events.isEmpty { Text("Events: " + n.events.joined(separator: "; ")).font(.caption2).foregroundStyle(.secondary) }
                            if !n.twists.isEmpty { Text("Twists: " + n.twists.joined(separator: "; ")).font(.caption2).foregroundStyle(.orange) }
                        }
                    }
                }
                Section("Locations") { ForEach(b.locations, id: \.self) { Text($0) } }
                Section("Important objects") { ForEach(b.objects, id: \.self) { Text($0) } }
                Section("Timeline") { ForEach(Array(b.timeline.enumerated()), id: \.offset) { Text($0.element).font(.caption) } }
            }.scrollContentBackground(.hidden)
        } else {
            EmptyState(icon: "book.closed", title: "No source book", message: "Import a PDF, EPUB, DOCX or TXT in Create to build a story bible.")
        }
    }
}

struct ProductionSettingsForm: View {
    let productionID: UUID
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var director: ProductionDirector
    @State private var p: Production?
    @State private var showImporter = false
    @State private var message: String?

    var body: some View {
        Form {
            if let binding = Binding($p) {
                Section("Production") {
                    TextField("Title", text: binding.title)
                    TextField("Genre", text: binding.genre)
                    TextField("Synopsis", text: binding.synopsis, axis: .vertical)
                    TextField("Visual style", text: binding.visualStyle, axis: .vertical)
                    Picker("Format", selection: binding.format) { ForEach(ProductionFormat.allCases) { Text($0.rawValue).tag($0) } }
                    Picker("Aspect ratio", selection: binding.aspectRatio) { ForEach(AspectRatio.allCases) { Text($0.rawValue).tag($0) } }
                    Stepper("Runtime target: \(String(format: "%.1f", binding.wrappedValue.runtimeTargetMinutes)) min", value: binding.runtimeTargetMinutes, in: 0.5...Production.maxRuntimeMinutes, step: 0.5)
                    Picker("Status", selection: binding.status) { ForEach(ProductionStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    TextField("Copyright", text: binding.copyright)
                    Picker("Colorist grade", selection: Binding(get: { UserDefaults.standard.string(forKey: "grade-\(productionID)") ?? "None" }, set: { UserDefaults.standard.set($0, forKey: "grade-\(productionID)") })) {
                        ForEach(ColorGrade.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                    }
                }
                Section("Universe") {
                    Picker("Cinematic universe", selection: binding.universeID) {
                        Text("Standalone").tag(UUID?.none)
                        ForEach(store.universes) { Text($0.name).tag(Optional($0.id)) }
                    }
                }
                Section("Source") {
                    Button("Import book or screenplay…") { showImporter = true }
                    if let m = message { Text(m).font(.caption) }
                }
                Section { Button("Save changes") { if var x = p { x.clampRuntime(); store.save(x) } }.bold() }
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear { p = store.production(productionID) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: DocumentTypes.all) { r in
            if case .success(let url) = r {
                do { try director.attachImport(try director.importDocument(url), to: productionID); p = store.production(productionID); message = "Imported \(url.lastPathComponent)." }
                catch { message = error.localizedDescription }
            }
        }
    }
}

enum DocumentTypes {
    static var all: [UTType] {
        var t: [UTType] = [.pdf, .plainText, .text, .epub]
        if let d = UTType(filenameExtension: "docx") { t.append(d) }
        if let f = UTType(filenameExtension: "fountain") { t.append(f) }
        if let f = UTType(filenameExtension: "fdx") { t.append(f) }
        return t
    }
}
