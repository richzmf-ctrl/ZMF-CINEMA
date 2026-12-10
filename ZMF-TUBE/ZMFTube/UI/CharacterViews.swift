import SwiftUI
import UIKit
import PhotosUI

/// Custom Characters — original fictional characters that exist independently of WorldFamilyTree.
struct CharacterStudioView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var newCharacterID: UUID?

    static let templates: [(String, String, String)] = [
        ("Blank character", "", ""),
        ("Hero", "Reluctant hero", "Brave but self-doubting; protects friends at any cost."),
        ("Best friend", "Loyal best friend", "Funny, honest, keeps the group together."),
        ("Rival", "Charming rival", "Competitive, proud, secretly lonely."),
        ("Mentor", "Mysterious mentor", "Calm, knows more than they say."),
        ("Love interest", "Romantic lead", "Warm, guarded, quietly funny."),
        ("Villain", "Supernatural antagonist", "Patient, persuasive, believes they are right."),
        ("Comic relief", "Chaotic comic relief", "Impulsive, kind-hearted, terrible at secrets.")
    ]

    var filtered: [FictionalCharacter] {
        let q = query.lowercased()
        return store.characters.filter { q.isEmpty || $0.name.lowercased().contains(q) || $0.archetype.lowercased().contains(q) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                Text("Create original characters from scratch — names, looks, personalities, relationships and powers. They don't need a WorldFamilyTree record, and they can be cast in MyStreet, original productions or become AI creators.")
                    .font(.footnote).foregroundStyle(ZMF.muted)
                Menu {
                    ForEach(Self.templates.indices, id: \.self) { i in
                        Button(Self.templates[i].0) { create(template: Self.templates[i]) }
                    }
                } label: { Label("New custom character", systemImage: "plus.circle.fill").font(.headline) }
            }
            Section("Characters (\(store.characters.count))") {
                if filtered.isEmpty { Text("No characters yet.").foregroundStyle(ZMF.muted) }
                ForEach(filtered) { c in
                    NavigationLink { CharacterEditorView(characterID: c.id) } label: { CharacterRow(character: c) }
                }
                .onDelete { idx in for i in idx { store.deleteCharacter(filtered[i]) } }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Custom Characters")
        .navigationDestination(item: $newCharacterID) { CharacterEditorView(characterID: $0) }
    }

    func create(template: (String, String, String)) {
        var c = FictionalCharacter(name: template.0 == "Blank character" ? "New Character" : "New \(template.0)")
        c.archetype = template.1
        c.personality = template.2
        let palette = ["E11D2E", "2F80ED", "27AE60", "9B51E0", "F2994A", "00B8A9", "EB5757", "F2C94C"]
        c.colorHex = palette[store.characters.count % palette.count]
        store.characters.append(c)
        newCharacterID = c.id
    }
}

struct CharacterRow: View {
    @EnvironmentObject var store: AppStore
    let character: FictionalCharacter
    var body: some View {
        HStack(spacing: 12) {
            InitialsAvatar(name: character.name, hex: character.colorHex, size: 44,
                           imageURL: AppPaths.reference(character.portraitFileName))
            VStack(alignment: .leading, spacing: 2) {
                Text(character.name).bold()
                Text(character.archetype.isEmpty ? character.source.rawValue : character.archetype).font(.caption).foregroundStyle(ZMF.muted)
                if let a = store.actor(character.actorID) {
                    HStack(spacing: 4) {
                        Image(systemName: character.actorLocked ? "lock.fill" : "person.fill").font(.caption2)
                        Text("Played by \(a.fullName)").font(.caption2)
                    }.foregroundStyle(.mint)
                } else {
                    Text("Not cast").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }
}

struct CharacterEditorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let characterID: UUID
    @State private var portraitItem: PhotosPickerItem?
    @State private var newRelTarget: UUID?
    @State private var newRelKind = "Best friend"

    var binding: Binding<FictionalCharacter> {
        Binding(get: { store.character(characterID) ?? FictionalCharacter(name: "Deleted") },
                set: { store.update($0) })
    }

    var body: some View {
        let c = binding.wrappedValue
        Form {
            Section {
                HStack {
                    InitialsAvatar(name: c.name, hex: c.colorHex, size: 72, imageURL: AppPaths.reference(c.portraitFileName))
                    VStack(alignment: .leading) {
                        PhotosPicker(selection: $portraitItem, matching: .images) { Text("Set concept art (your image)") }
                        Text("Concept art is your own image. AI portrait generation is not available in v0.1.0.").font(.caption2).foregroundStyle(ZMF.muted)
                    }
                }
                TextField("Name", text: binding.name).font(.title3.bold())
                Picker("Type", selection: binding.source) { ForEach(CharacterSource.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                LabeledField(label: "Archetype / role", text: binding.archetype)
                LabeledField(label: "Age", text: binding.age)
                LabeledField(label: "Pronouns", text: binding.pronouns)
            }
            Section("Personality & story") {
                LabeledField(label: "Personality", text: binding.personality, axis: .vertical)
                LabeledField(label: "Backstory", text: binding.backstory, axis: .vertical)
                LabeledField(label: "Goals", text: binding.goals, axis: .vertical)
                LabeledField(label: "Catchphrases / speech style", text: binding.catchphrases, axis: .vertical)
                LabeledField(label: "Supernatural abilities", text: binding.abilities, axis: .vertical)
                JarvisButton(title: "Develop this character with JARVIS") {
                    let prompt = "Develop an original fictional character for a photorealistic live-action young-adult drama. Name: \(c.name). Archetype: \(c.archetype). Personality notes: \(c.personality). Write a 120-word backstory, three goals, and two signature speech habits. Plain text with headings BACKSTORY, GOALS, SPEECH."
                    let r = try await Jarvis.ask(prompt, department: .screenwriter)
                    var x = binding.wrappedValue
                    x.backstory = r
                    binding.wrappedValue = x
                }
            }
            Section("Look") {
                LabeledField(label: "Appearance", text: binding.appearance, axis: .vertical)
                LabeledField(label: "Wardrobe", text: binding.wardrobe, axis: .vertical)
            }
            Section("Casting") {
                Picker("Actor", selection: binding.actorID) {
                    Text("Not cast").tag(UUID?.none)
                    ForEach(store.actors.filter { $0.castingEligible || $0.id == c.actorID }) { a in Text(a.fullName).tag(Optional(a.id)) }
                }
                Toggle("Lock casting", isOn: binding.actorLocked).disabled(c.actorID == nil)
                Button { createActorFromCharacter() } label: { Label("Create a new digital actor from this character", systemImage: "person.badge.plus") }
                    .disabled(c.actorID != nil)
                Picker("Borrow Performance DNA from", selection: binding.performanceActorID) {
                    Text("Actor's own").tag(UUID?.none)
                    ForEach(store.actors.filter { !$0.performance.references.isEmpty }) { a in Text(a.fullName).tag(Optional(a.id)) }
                }
                Text("Performance DNA controls movement and delivery only. The character keeps the cast actor's face and voice.").font(.caption2).foregroundStyle(ZMF.muted)
            }
            Section("Fictional relationships") {
                Text("These never change real genealogy.").font(.caption2).foregroundStyle(ZMF.muted)
                ForEach(c.relationships) { r in
                    HStack { Text(r.kind).bold(); Text(store.character(r.otherCharacterID)?.name ?? "Deleted") }
                }
                .onDelete { idx in var x = binding.wrappedValue; x.relationships.remove(atOffsets: idx); binding.wrappedValue = x }
                Picker("Related to", selection: $newRelTarget) {
                    Text("Choose…").tag(UUID?.none)
                    ForEach(store.characters.filter { $0.id != characterID }) { o in Text(o.name).tag(Optional(o.id)) }
                }
                TextField("Relationship (e.g. Sister, Rival)", text: $newRelKind)
                Button("Add relationship") { addRelationship() }.disabled(newRelTarget == nil || newRelKind.isEmpty)
            }
            Section("Universe") {
                LabeledField(label: "Universe ID", text: binding.universeID)
                Picker("Canon status", selection: binding.canon) {
                    ForEach(["Draft", "Canon", "Alternate universe", "Non-canon"], id: \.self) { Text($0).tag($0) }
                }
            }
            Section {
                Button("Delete character", role: .destructive) { store.deleteCharacter(c); dismiss() }
            }
        }
        .navigationTitle(c.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: portraitItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data),
                   let name = MediaImporter.saveJPEG(img, folder: AppPaths.references) {
                    var x = binding.wrappedValue
                    x.portraitFileName = name
                    binding.wrappedValue = x
                }
                portraitItem = nil
            }
        }
    }

    func addRelationship() {
        guard let target = newRelTarget else { return }
        var x = binding.wrappedValue
        x.relationships.append(CharacterRelationship(otherCharacterID: target, kind: newRelKind))
        binding.wrappedValue = x
        newRelTarget = nil
    }

    func createActorFromCharacter() {
        let c = binding.wrappedValue
        var a = DigitalActor(fullName: c.name + " (actor)")
        a.origin = .customCharacter
        a.sourceCharacterID = c.id
        a.ageAppearance = c.age
        a.faceDescription = c.appearance
        a.bodyDescription = c.appearance
        a.approvedForCasting = true
        a.permissions.consentNote = "Original synthetic actor for a fictional character — not based on a real person."
        if let p = c.portraitFileName { a.references = [ReferenceImage(fileName: p, kind: .other, approved: true, generated: false, note: "Concept art supplied by owner")] }
        store.actors.append(a)
        var x = c
        x.actorID = a.id
        x.actorLocked = true
        binding.wrappedValue = x
    }
}
