import SwiftUI
import UniformTypeIdentifiers

// MARK: - Book library

struct BookLibraryView: View {
    @EnvironmentObject var store: AppStore
    @State private var showImporter = false
    @State private var importing = false
    @State private var message: String?

    static var bookTypes: [UTType] {
        var t: [UTType] = [.pdf, .plainText]
        if let epub = UTType("org.idpf.epub-container") { t.append(epub) }
        if let epub = UTType(filenameExtension: "epub"), !t.contains(epub) { t.append(epub) }
        return t
    }

    var body: some View {
        List {
            Section {
                Text("Import a book or manuscript as a PDF or EPUB. JARVIS reads all of it on this iPhone, plans a season or a feature film of the length you choose, and writes the screenplay section by section.")
                    .font(.caption).foregroundStyle(ZMF.muted)
                Button { showImporter = true } label: {
                    HStack { if importing { ProgressView() } else { Image(systemName: "square.and.arrow.down") }; Text(importing ? "Reading the file…" : "Import PDF or EPUB") }
                }.disabled(importing)
                if let message { Text(message).font(.caption2).foregroundStyle(.orange) }
                if !Jarvis.isAvailable {
                    Text("JARVIS: \(Jarvis.availabilityDescription). Books can be imported now, but writing the screenplay needs the on-device model.").font(.caption2).foregroundStyle(.orange)
                }
            }
            Section("Books") {
                if store.library.books.isEmpty { Text("No books yet.").foregroundStyle(ZMF.muted) }
                ForEach(store.library.books) { b in
                    NavigationLink { BookDetailView(bookID: b.id) } label: {
                        VStack(alignment: .leading) {
                            Text(b.title).bold()
                            Text("\(b.format) · \(b.wordCount.formatted()) words\(b.author.isEmpty ? "" : " · \(b.author)")").font(.caption).foregroundStyle(ZMF.muted)
                        }
                    }
                }
                .onDelete { idx in
                    let ids = idx.map { store.library.books[$0].id }
                    for b in store.library.books where ids.contains(b.id) {
                        try? FileManager.default.removeItem(at: AppPaths.books.appendingPathComponent(b.textFileName))
                    }
                    var lib = store.library
                    lib.books.removeAll { ids.contains($0.id) }
                    lib.plans.removeAll { ids.contains($0.bookID) }
                    store.library = lib
                }
            }
        }
        .navigationTitle("Book to Screenplay")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.bookTypes) { result in
            switch result {
            case .success(let url): importBook(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    func importBook(_ url: URL) {
        importing = true
        message = nil
        let scoped = url.startAccessingSecurityScopedResource()
        Task {
            do {
                let ex = try await Task.detached(priority: .userInitiated) { () -> BookImporter.Extracted in
                    try BookImporter.extract(from: url)
                }.value
                let name = UUID().uuidString + ".txt"
                try ex.text.write(to: AppPaths.books.appendingPathComponent(name), atomically: true, encoding: .utf8)
                let words = ex.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
                var lib = store.library
                lib.books.insert(SourceBook(title: ex.title, author: ex.author, format: ex.format, textFileName: name, wordCount: words), at: 0)
                store.library = lib
                message = "Imported \"\(ex.title)\" — \(words.formatted()) words."
            } catch {
                message = error.localizedDescription
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
            importing = false
        }
    }
}

// MARK: - One book: choose the length and start

struct BookDetailView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner
    let bookID: UUID
    @State private var isFeature = false
    @State private var episodes = 8
    @State private var minutes: Double = 22
    @State private var featureMinutes: Double = 90
    @State private var writeScripts = true

    var book: SourceBook? { store.library.books.first { $0.id == bookID } }
    var plans: [AdaptationPlan] { store.library.plans.filter { $0.bookID == bookID } }
    var runtime: Double { isFeature ? featureMinutes : minutes }
    var totalSections: Int { BookAdapter.sections(forMinutes: runtime) * (isFeature ? 1 : episodes) }

    var rightsBinding: Binding<Bool> {
        Binding(get: { book?.rightsConfirmed ?? false },
                set: { v in
                    if let i = store.library.books.firstIndex(where: { $0.id == bookID }) { store.library.books[i].rightsConfirmed = v }
                })
    }

    var body: some View {
        if let b = book {
            Form {
                Section(b.title) {
                    LabeledContent("Format", value: b.format)
                    LabeledContent("Length", value: "\(b.wordCount.formatted()) words")
                    if !b.author.isEmpty { LabeledContent("Author", value: b.author) }
                    Toggle("I wrote this, it is in the public domain, or I have permission to adapt it", isOn: rightsBinding)
                }
                Section {
                    Picker("Make a", selection: $isFeature) {
                        Text("Season").tag(false)
                        Text("Feature film").tag(true)
                    }.pickerStyle(.segmented)
                    if isFeature {
                        Picker("Film length", selection: $featureMinutes) {
                            ForEach([45.0, 60, 75, 90, 105, 120, 150, 180], id: \.self) { m in Text("\(Int(m)) minutes").tag(m) }
                        }
                    } else {
                        Stepper("\(episodes) episodes", value: $episodes, in: 1...40)
                        Picker("Each episode", selection: $minutes) {
                            ForEach([5.0, 10, 15, 22, 30, 45, 60], id: \.self) { m in Text("\(Int(m)) minutes").tag(m) }
                        }
                    }
                    Toggle("Write every script now", isOn: $writeScripts)
                    LabeledContent("Total screen time", value: (runtime * Double(isFeature ? 1 : episodes) * 60).timecode)
                    LabeledContent("Script sections to write", value: "\(totalSections)")
                } header: { Text("How long should it be?") } footer: {
                    Text(writeScripts
                         ? "This is a long job: JARVIS first reads the whole book, then writes \(totalSections) sections one at a time. Expect it to take from many minutes to several hours. It runs in the CHRONOS queue, saves after every section and resumes if interrupted. Keep the iPhone charging with Studio Mode on."
                         : "JARVIS reads the whole book and plans every episode with an outline for each section. You can then write sections yourself or with JARVIS inside each episode.")
                }
                Section {
                    Button { start(b) } label: { Label("Start adaptation", systemImage: "play.circle.fill").font(.headline) }
                        .disabled(!b.rightsConfirmed || !Jarvis.isAvailable)
                    if !b.rightsConfirmed { Text("Confirm above that you may adapt this book.").font(.caption2).foregroundStyle(.orange) }
                    if !Jarvis.isAvailable { Text("JARVIS: \(Jarvis.availabilityDescription)").font(.caption2).foregroundStyle(.orange) }
                }
                if !plans.isEmpty {
                    Section("Adaptations of this book") {
                        ForEach(plans) { plan in planRow(plan) }
                    }
                }
            }
            .navigationTitle("Adapt book")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("This book was removed.")
        }
    }

    @ViewBuilder func planRow(_ plan: AdaptationPlan) -> some View {
        let job = store.db.jobs.last { $0.kind == .adaptBook && $0.targetID == plan.id }
        VStack(alignment: .leading, spacing: 4) {
            Text(plan.isFeature ? "Feature film · \(Int(plan.minutesPerEpisode)) min" : "Season · \(plan.episodes) × \(Int(plan.minutesPerEpisode)) min").font(.footnote.bold())
            if let job {
                if job.state == .done || job.state == .failed {
                    Text(job.message).font(.caption2).foregroundStyle(job.state == .failed ? Color.red : ZMF.muted)
                } else {
                    ProgressView(value: job.progress) { Text(job.message.isEmpty ? job.state.rawValue : job.message).font(.caption2) }
                }
                if job.state == .failed {
                    Button("Resume from the last saved step") { runner.retry(job.id) }.font(.caption).buttonStyle(.borderless)
                }
            }
            if let pid = plan.productionID, store.production(pid) != nil {
                NavigationLink { ProductionDetailView(productionID: pid) } label: { Label("Open the production", systemImage: "film.stack") }.font(.caption)
            }
        }
    }

    func start(_ b: SourceBook) {
        var plan = AdaptationPlan(bookID: b.id)
        plan.isFeature = isFeature
        plan.episodes = isFeature ? 1 : episodes
        plan.minutesPerEpisode = runtime
        plan.writeScripts = writeScripts
        store.library.plans.append(plan)
        runner.enqueue(.adaptBook, title: "Adapt \(b.title)", target: plan.id, priority: 1)
    }
}
