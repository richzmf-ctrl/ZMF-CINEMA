// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Digital Actor Creation Studio (spec §9) + Automatic Casting Director (spec §10).

import PhotosUI
import SwiftUI
import ZMFCore

struct CastingView: View {
    @EnvironmentObject var store: StudioStore
    @AppStorage("currentProduction") private var currentID = ""
    @State private var tab = 0
    @State private var newActor: ActorProfile?

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) { Text("Casting breakdown").tag(0); Text("Actor library").tag(1) }.pickerStyle(.segmented).padding()
            if tab == 0 { castingBreakdown } else { library }
        }
        .studioBackground()
        .navigationTitle("Casting")
        .sheet(item: $newActor) { a in NavigationStack { ActorEditorView(actor: a) } }
    }

    var library: some View {
        List {
            Section {
                Button { newActor = ActorProfile(name: "New Actor") } label: { Label("Create digital actor", systemImage: "person.crop.circle.badge.plus") }
                Text("Reference-based generation uses your photos as identity prompts and img2img references. It does not guarantee a perfect photoreal digital human.").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(store.actors) { a in
                NavigationLink { ActorEditorView(actor: a) } label: { ActorRow(actor: a) }
            }.onDelete { idx in idx.map { store.actors[$0] }.forEach(store.delete) }
        }.scrollContentBackground(.hidden)
    }

    @ViewBuilder var castingBreakdown: some View {
        ProductionPicker(selection: $currentID).padding(.horizontal)
        if let p = store.current(currentID) {
            List {
                ForEach(RoleCategory.allCases, id: \.self) { cat in
                    let roles = p.characters.filter { $0.category == cat }
                    if !roles.isEmpty {
                        Section(cat.rawValue) {
                            ForEach(roles) { r in CastingRow(production: p, role: r) }
                        }
                    }
                }
                if p.characters.isEmpty { Text("Write or import a screenplay to generate the casting breakdown.").font(.caption) }
            }.scrollContentBackground(.hidden)
        } else {
            EmptyState(icon: "person.3", title: "Choose a production", message: "The casting breakdown is generated from its screenplay.")
        }
    }
}

struct ActorRow: View {
    let actor: ActorProfile
    var body: some View {
        HStack {
            ActorThumb(actor: actor).frame(width: 48, height: 48)
            VStack(alignment: .leading) {
                Text(actor.name).font(.headline)
                Text("\(actor.actorCode) · \(actor.representation.rawValue)").font(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Label(actor.consent.allowsAppearance ? "Appearance" : "No appearance consent", systemImage: actor.consent.allowsAppearance ? "checkmark.shield" : "exclamationmark.shield").foregroundStyle(actor.consent.allowsAppearance ? .green : .orange)
                    Label(actor.voice.hasCloneConditioning ? "Voice profile" : "No voice", systemImage: "waveform").foregroundStyle(actor.voice.hasCloneConditioning ? .green : .secondary)
                }.font(.caption2)
            }
        }
    }
}

struct ActorThumb: View {
    let actor: ActorProfile
    var body: some View {
        Group {
            if let r = actor.references.first(where: { !$0.isVideo }), let img = UIImage(contentsOfFile: AppPaths.actor(actor.id).appendingPathComponent(r.fileName).path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else { Image(systemName: "person.crop.square").resizable().scaledToFit().foregroundStyle(Theme.gold.opacity(0.6)) }
        }.clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct CastingRow: View {
    let production: Production
    let role: CharacterRole
    @EnvironmentObject var store: StudioStore
    var body: some View {
        let a = production.assignment(for: role.id)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(role.name).font(.subheadline.bold())
                Spacer()
                Text(role.speaking ? "\(role.lineCount) lines" : "non-speaking").font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Picker("Actor", selection: Binding(get: { a?.actorID }, set: { assign($0) })) {
                    Text("Uncast").tag(UUID?.none)
                    ForEach(store.actors) { Text($0.name + ($0.consent.isActive ? "" : " (no consent)")).tag(Optional($0.id)) }
                }.pickerStyle(.menu)
                if let a {
                    Toggle(isOn: Binding(get: { a.locked }, set: { v in store.update(production.id) { p in if let i = p.casting.firstIndex(where: { $0.id == a.id }) { p.casting[i].locked = v } } })) {
                        Image(systemName: a.locked ? "lock.fill" : "lock.open")
                    }.toggleStyle(.button).accessibilityLabel(a.locked ? "Casting locked" : "Casting unlocked")
                }
            }
            Picker("Category", selection: Binding(get: { role.category }, set: { c in store.update(production.id) { p in if let i = p.characters.firstIndex(where: { $0.id == role.id }) { p.characters[i].category = c } } })) {
                ForEach(RoleCategory.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).font(.caption)
            TextField("Wardrobe for this role", text: Binding(get: { role.wardrobe }, set: { w in store.update(production.id) { p in if let i = p.characters.firstIndex(where: { $0.id == role.id }) { p.characters[i].wardrobe = w } } }))
                .font(.caption)
        }
    }
    func assign(_ actorID: UUID?) {
        store.update(production.id) { p in
            if let existing = p.casting.firstIndex(where: { $0.characterID == role.id }) {
                if let id = actorID { p.casting[existing].actorID = id } else { p.casting.remove(at: existing) }
            } else if let id = actorID { p.casting.append(CastingAssignment(characterID: role.id, actorID: id, locked: true)) }
        }
    }
}

struct ActorEditorView: View {
    @State var actor: ActorProfile
    @EnvironmentObject var store: StudioStore
    @Environment(\.dismiss) var dismiss
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var kind: ReferenceKind = .front
    @State private var cutoutPreview: UIImage?

    var body: some View {
        Form {
            Section("Identity") {
                TextField("Actor name", text: $actor.name)
                LabeledContent("Actor ID", value: actor.actorCode)
                Picker("Representation", selection: $actor.representation) { ForEach(ActorRepresentation.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                TextField("Appearance descriptors (age, build, features)", text: $actor.appearanceDescriptors, axis: .vertical)
                TextField("Hair & wardrobe references", text: $actor.hairAndWardrobe, axis: .vertical)
                TextField("Expression references", text: $actor.expressionNotes)
                TextField("Movement references", text: $actor.movementNotes)
                TextField("Performance style", text: $actor.performanceStyle)
            }
            Section("Consent & authorized usage") {
                Toggle("This is me", isOn: $actor.consent.isSelf)
                if !actor.consent.isSelf { TextField("Performer's legal name", text: $actor.consent.performerName) }
                Toggle("Performer consents to appearance use", isOn: $actor.consent.appearanceConsent)
                Toggle("Performer consents to voice cloning", isOn: $actor.consent.voiceConsent)
                TextField("Authorized usage scope", text: $actor.consent.usageScope, axis: .vertical)
                if actor.consent.isActive {
                    Text("Granted \(actor.consent.grantedAt!.formatted())").font(.caption)
                    Button("Revoke consent", role: .destructive) { actor.consent.revokedAt = Date() }
                } else {
                    Button("Record consent now") { actor.consent.grantedAt = Date(); actor.consent.revokedAt = nil }
                        .disabled(!actor.consent.appearanceConsent && !actor.consent.voiceConsent)
                }
            }
            Section("Reference media") {
                Picker("Type", selection: $kind) { ForEach(ReferenceKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) { Label("Add photos or performance videos", systemImage: "photo.on.rectangle.angled") }
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(actor.references) { r in
                            VStack {
                                if r.isVideo { Image(systemName: "video.fill").frame(width: 80, height: 80).background(Theme.panel) }
                                else if let img = UIImage(contentsOfFile: AppPaths.actor(actor.id).appendingPathComponent(r.fileName).path) { Image(uiImage: img).resizable().scaledToFill().frame(width: 80, height: 80).clipped() }
                                Text(r.kind.rawValue).font(.caption2)
                            }.contextMenu { Button("Remove", role: .destructive) { remove(r) } }
                        }
                    }
                }
                if let first = actor.references.first(where: { !$0.isVideo }) {
                    Button("Preview segmentation cut-out") {
                        if let img = UIImage(contentsOfFile: AppPaths.actor(actor.id).appendingPathComponent(first.fileName).path)?.cgImage, let c = RenderEngine.cutout(img) { cutoutPreview = UIImage(cgImage: c) }
                    }
                    if let c = cutoutPreview { Image(uiImage: c).resizable().scaledToFit().frame(height: 160).background(Color.green.opacity(0.3)) }
                }
            }
            Section("Appearance controls") {
                TextField("Hairstyle", text: $actor.appearance.hairstyle)
                TextField("Hair color", text: $actor.appearance.hairColor)
                TextField("Makeup", text: $actor.appearance.makeup)
                TextField("Clothing", text: $actor.appearance.clothing)
                TextField("Costume", text: $actor.appearance.costume)
                TextField("Facial expression", text: $actor.appearance.expression)
                TextField("Accessories", text: $actor.appearance.accessories)
                TextField("Cinematic lighting", text: $actor.appearance.lighting)
                Text("Prompt: " + actor.identityPrompt).font(.caption2).foregroundStyle(.secondary)
            }
            Section("Voice") {
                NavigationLink("Open in Voice Studio") { VoiceProfileView(actorID: actor.id) }
            }
            Section {
                Button("Save actor") { store.save(actor); dismiss() }.bold()
            }
        }
        .navigationTitle(actor.name)
        .onChange(of: photoItems) { _, items in Task { await importItems(items) } }
        .onDisappear { if store.actors.contains(where: { $0.id == actor.id }) { store.save(actor) } }
    }

    func importItems(_ items: [PhotosPickerItem]) async {
        for item in items {
            let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let name = "\(kind.rawValue.replacingOccurrences(of: " ", with: "-"))-\(UUID().uuidString.prefix(6)).\(isVideo ? "mov" : "jpg")"
            let payload = isVideo ? data : (UIImage(data: data)?.jpegData(compressionQuality: 0.9) ?? data)
            try? AppPaths.write(payload, to: AppPaths.actor(actor.id).appendingPathComponent(name))
            actor.references.append(ReferenceMedia(kind: kind, fileName: name, isVideo: isVideo))
        }
        photoItems = []
        store.save(actor)
    }

    func remove(_ r: ReferenceMedia) {
        try? FileManager.default.removeItem(at: AppPaths.actor(actor.id).appendingPathComponent(r.fileName))
        actor.references.removeAll { $0.id == r.id }
        store.save(actor)
    }
}
