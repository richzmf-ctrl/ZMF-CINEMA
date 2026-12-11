import SwiftUI
import UIKit

struct CreateHubView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var runner: JobRunner

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { JarvisView() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "brain.head.profile").font(.title2).foregroundStyle(ZMF.red)
                            VStack(alignment: .leading) {
                                Text("J.A.R.V.I.S.").bold()
                                Text(Jarvis.availabilityDescription).font(.caption).foregroundStyle(Jarvis.isAvailable ? Color.green : Color.orange)
                            }
                        }
                    }
                    if let ms = store.db.productions.first(where: { $0.kind == .myStreet }) {
                        NavigationLink { ProductionDetailView(productionID: ms.id) } label: {
                            Label("MyStreet: Live Action Studio", systemImage: "house.and.flag.fill")
                        }
                    }
                    NavigationLink { ProductionsListView() } label: { Label("Productions & episodes", systemImage: "film.stack") }
                    NavigationLink { BookLibraryView() } label: { Label("Book to Screenplay (PDF / EPUB)", systemImage: "book.pages") }
                }
                Section("Characters & cast") {
                    NavigationLink { CharacterStudioView() } label: { Label("Custom Characters (no family tree needed)", systemImage: "person.crop.rectangle.stack") }
                    NavigationLink { Protected(reason: "The Actor Reference Vault is protected.") { ActorStudioView() } } label: { Label("Digital Actor Studio", systemImage: "person.crop.square.filled.and.at.rectangle") }
                    NavigationLink { Protected(reason: "Your family tree is protected.") { FamilyTreeView() } } label: { Label("WorldFamilyTree casting browser", systemImage: "tree") }
                    NavigationLink { Protected(reason: "Voice Lab is protected.") { VoiceLabView() } } label: { Label("Voice Lab", systemImage: "waveform") }
                    NavigationLink { LocationStudioView() } label: { Label("Location Studio", systemImage: "map") }
                }
                Section("Production") {
                    NavigationLink { RealityRemakeView() } label: { Label("Reality Remake Engine (source analysis)", systemImage: "wand.and.rays") }
                    NavigationLink { VideoGenerationStatusView() } label: {
                        HStack { Label("Neural video generation", systemImage: "sparkles.tv"); Spacer(); StatusBadge(status: .missingModel) }
                    }
                    NavigationLink { EditorView() } label: { Label("Video editor", systemImage: "timeline.selection") }
                    NavigationLink { QueueView() } label: {
                        HStack {
                            Label("CHRONOS production queue", systemImage: "calendar.badge.clock")
                            Spacer()
                            let active = store.db.jobs.filter { $0.state != .done && $0.state != .failed }.count
                            if active > 0 { Pill(text: "\(active)") }
                        }
                    }
                    NavigationLink { ReleaseCalendarView() } label: { Label("Release calendar", systemImage: "calendar") }
                }
                Section("Creator network") {
                    NavigationLink { Protected(reason: "The Lifesteal SMP control room and its live streams are admin only.") { SMPListView() } } label: { Label("SMP worlds — AI creators play Minecraft", systemImage: "gamecontroller.fill") }
                    NavigationLink { HouseListView() } label: { Label("Isolated House — reality competition show", systemImage: "house.lodge.fill") }
                    NavigationLink { CreatorStudioView() } label: { Label("Creator Studio — AI YouTubers", systemImage: "person.2.wave.2") }
                }
                Section("System") {
                    NavigationLink { ModelManagerView() } label: { Label("Model Manager", systemImage: "cpu") }
                    NavigationLink { HardwareView() } label: { Label("Hardware & benchmark", systemImage: "speedometer") }
                    NavigationLink { StorageView() } label: { Label("Storage manager", systemImage: "internaldrive") }
                    NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                    NavigationLink { PrivacyView() } label: { Label("Privacy & permissions", systemImage: "hand.raised") }
                    NavigationLink { DiagnosticsView() } label: { Label("Diagnostics & feature status", systemImage: "stethoscope") }
                }
            }
            .navigationTitle("Create")
        }
    }
}

// MARK: - JARVIS chat

struct JarvisView: View {
    @EnvironmentObject var store: AppStore
    @State private var department: Department = .jarvis
    @State private var productionID: UUID?
    @State private var input = ""
    @State private var messages: [ChatMessage] = []
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Department", selection: $department) { ForEach(Department.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Memory", selection: $productionID) {
                    Text("No production").tag(UUID?.none)
                    ForEach(store.db.productions) { Text($0.title).tag(Optional($0.id)) }
                }
            }.font(.footnote).padding(.horizontal)
            if !Jarvis.isAvailable {
                UnavailableNote(title: "On-device language model unavailable",
                                detail: "\(Jarvis.availabilityDescription). JARVIS uses Apple's on-device foundation model (iOS 26, Apple Intelligence on). Nothing is sent to a server, and no fake replies are shown.",
                                status: .restrictedByIOS).padding()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(messages) { m in
                            VStack(alignment: m.fromUser ? .trailing : .leading, spacing: 2) {
                                if !m.fromUser { Text(m.department.rawValue).font(.caption2).foregroundStyle(ZMF.muted) }
                                Text(m.text).textSelection(.enabled).padding(10)
                                    .background(m.fromUser ? ZMF.red.opacity(0.85) : ZMF.card, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .frame(maxWidth: .infinity, alignment: m.fromUser ? .trailing : .leading)
                            .id(m.id)
                        }
                        if busy { ProgressView().padding() }
                    }.padding()
                }
                .onChange(of: messages.count) { _, _ in if let last = messages.last { proxy.scrollTo(last.id) } }
            }
            HStack {
                TextField("Ask \(department.rawValue)…", text: $input, axis: .vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
                Button { send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty || busy || !Jarvis.isAvailable)
            }.padding()
            if let pid = productionID, let p = store.production(pid), !messages.isEmpty, messages.last?.fromUser == false {
                Button("Save last reply to \(p.title) memory") {
                    if var prod = store.production(pid), let last = messages.last {
                        prod.memory.append(String(last.text.prefix(600)))
                        store.update(prod)
                    }
                }.font(.caption).padding(.bottom, 6)
            }
        }
        .background(ZMF.black)
        .navigationTitle("J.A.R.V.I.S.")
        .navigationBarTitleDisplayMode(.inline)
    }

    func send() {
        let text = input
        input = ""
        messages.append(ChatMessage(fromUser: true, department: department, text: text))
        busy = true
        let dept = department
        var memory = store.production(productionID)?.memory ?? []
        if let p = store.production(productionID), !p.castSlots.isEmpty {
            memory.append("Series cast (character played by actor): " + String(store.castDescription(p).prefix(500)))
        }
        let context = messages.suffix(6).map { ($0.fromUser ? "User: " : "Assistant: ") + $0.text }.joined(separator: "\n")
        Task {
            do {
                let reply = try await Jarvis.ask("Conversation so far:\n\(context)\n\nRespond to the user's last message.", department: dept, memory: memory)
                messages.append(ChatMessage(fromUser: false, department: dept, text: reply))
            } catch {
                messages.append(ChatMessage(fromUser: false, department: dept, text: "⚠️ \(error.localizedDescription)"))
            }
            busy = false
        }
    }
}
