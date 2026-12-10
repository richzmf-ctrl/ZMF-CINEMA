import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FamilyTreeView: View {
    @EnvironmentObject var store: AppStore
    @State private var showImport = false
    @State private var query = ""
    @State private var message: String?

    var filtered: [GenealogyPerson] {
        let q = query.lowercased()
        let list = q.isEmpty ? store.genealogy : store.genealogy.filter { $0.fullName.lowercased().contains(q) || $0.birthPlace.lowercased().contains(q) }
        return Array(list.prefix(500))
    }

    func subtitle(_ p: GenealogyPerson) -> String {
        var parts: [String] = []
        if !p.birthDate.isEmpty { parts.append("b. " + p.birthDate) }
        if !p.deathDate.isEmpty { parts.append("d. " + p.deathDate) }
        if !p.birthPlace.isEmpty { parts.append(p.birthPlace) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        List {
            Section {
                Button { showImport = true } label: { Label("Import GEDCOM (.ged) from Files", systemImage: "square.and.arrow.down") }
                Text("Genealogy is stored in its own database. Fictional storylines never modify these real relationships.").font(.caption).foregroundStyle(ZMF.muted)
                if let message { Text(message).font(.footnote) }
            }
            Section("People (\(store.genealogy.count))") {
                if store.genealogy.isEmpty { Text("No family tree imported yet.").foregroundStyle(ZMF.muted) }
                ForEach(filtered) { p in
                    NavigationLink { PersonDetailView(personID: p.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(p.fullName).bold()
                                if p.possiblyLiving { Pill(text: "Possibly living", color: .orange) }
                                if store.actors.contains(where: { $0.genealogyID == p.id }) { Pill(text: "Actor", color: .mint) }
                            }
                            Text(subtitle(p)).font(.caption).foregroundStyle(ZMF.muted)
                        }
                    }
                }
                if store.genealogy.count > 500 && query.isEmpty { Text("Showing first 500 — search to find others.").font(.caption) }
            }
            if !store.genealogy.isEmpty {
                Section { Button("Remove imported family tree", role: .destructive) { store.genealogy = [] } }
            }
        }
        .searchable(text: $query, prompt: "Search people or places")
        .navigationTitle("WorldFamilyTree")
        .fileImporter(isPresented: $showImport, allowedContentTypes: [UTType(filenameExtension: "ged") ?? .data, .data, .plainText]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { message = "Could not read the file."; return }
            let people = GEDCOMParser.parse(GEDCOMParser.decode(data))
            if people.isEmpty { message = "No individuals found — is this a GEDCOM file?"; return }
            store.genealogy = people
            message = "Imported \(people.count) people from \(url.lastPathComponent)."
        }
    }
}

struct PersonDetailView: View {
    @EnvironmentObject var store: AppStore
    let personID: String
    @State private var consentLikeness = false
    @State private var consentVoice = false
    @State private var consentNote = ""
    @State private var created: UUID?

    var body: some View {
        if let p = store.person(personID) {
            Form {
                Section("Record") {
                    LabeledContent("Name", value: p.fullName)
                    if !p.sex.isEmpty { LabeledContent("Sex", value: p.sex) }
                    if !p.birthDate.isEmpty { LabeledContent("Born", value: [p.birthDate, p.birthPlace].filter { !$0.isEmpty }.joined(separator: ", ")) }
                    if !p.deathDate.isEmpty { LabeledContent("Died", value: [p.deathDate, p.deathPlace].filter { !$0.isEmpty }.joined(separator: ", ")) }
                    if !p.notes.isEmpty { Text(p.notes).font(.caption) }
                }
                Section("Family (genealogical — read only)") {
                    relation("Parents", p.parentIDs)
                    relation("Spouses", p.spouseIDs)
                    relation("Children", p.childIDs)
                    relation("Siblings", GEDCOMParser.siblings(of: p, in: store.genealogy).map { $0.id })
                }
                Section {
                    if let a = store.actors.first(where: { $0.genealogyID == p.id }) {
                        NavigationLink { ActorDetailView(actorID: a.id) } label: { Label("Open digital actor: \(a.fullName)", systemImage: "person.crop.square") }
                    } else {
                        if p.possiblyLiving {
                            Toggle("I have this person's permission to use their likeness", isOn: $consentLikeness)
                            Toggle("I have permission to use their voice", isOn: $consentVoice)
                            TextField("Consent note (who, when, scope)", text: $consentNote)
                        } else {
                            Text("Deceased ancestor. Without reliable photographs, any appearance will be labeled a fictional visual interpretation.").font(.caption)
                        }
                        Button { createActor(p) } label: { Label("Create digital actor from this person", systemImage: "person.badge.plus") }
                    }
                } header: { Text("Casting") } footer: {
                    Text("A WorldFamilyTree actor can play any fictional role. Simulated events are never attributed to the real person.")
                }
            }
            .navigationTitle(p.fullName)
            .navigationDestination(item: $created) { ActorDetailView(actorID: $0) }
        } else {
            Text("Person not found.")
        }
    }

    @ViewBuilder func relation(_ title: String, _ ids: [String]) -> some View {
        if !ids.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.bold())
                ForEach(ids, id: \.self) { id in
                    if let o = store.person(id) {
                        NavigationLink { PersonDetailView(personID: o.id) } label: { Text(o.fullName).font(.footnote) }
                    }
                }
            }
        }
    }

    func createActor(_ p: GenealogyPerson) {
        var a = DigitalActor(fullName: p.fullName)
        a.origin = .worldFamilyTree
        a.genealogyID = p.id
        a.permissions.subjectIsLiving = p.possiblyLiving
        a.permissions.likenessConsent = consentLikeness
        a.permissions.voiceConsent = consentVoice
        a.permissions.consentNote = consentNote
        if consentLikeness || consentVoice { a.permissions.recordedAt = Date() }
        a.isHistoricalInterpretation = !p.possiblyLiving
        a.approvedForCasting = !p.possiblyLiving || consentLikeness
        if let y = p.birthYear, !p.possiblyLiving { a.ageAppearance = "Born \(y)" }
        store.actors.append(a)
        created = a.id
    }
}
