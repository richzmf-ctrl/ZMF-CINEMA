import SwiftUI
import UIKit

// MARK: - Tag characters on a source shot

struct TagCharactersView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let manifestID: UUID
    let shotID: UUID
    let productionID: UUID

    @State private var box = CGRect(x: 0.3, y: 0.15, width: 0.4, height: 0.7)
    @State private var slotID: UUID?
    @State private var busy = false
    @State private var note: String?

    var shot: ManifestShot? {
        store.db.manifests.first { $0.id == manifestID }?.shots.first { $0.id == shotID }
    }
    var image: UIImage? {
        guard let url = AppPaths.thumb(shot?.keyframeFileName) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
    var slots: [CastSlot] { store.production(productionID)?.castSlots ?? [] }
    var tags: [RoleTag] { shot?.roleTags ?? [] }

    func roleName(_ id: UUID) -> String { slots.first { $0.id == id }?.roleName ?? "Removed role" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let img = image {
                    Image(uiImage: img).resizable().aspectRatio(contentMode: .fit)
                        .overlay { GeometryReader { geo in boxes(geo.size) } }
                        .frame(maxHeight: 280)
                        .padding(.horizontal)
                } else {
                    Text("This shot has no keyframe image.").foregroundStyle(ZMF.muted).padding()
                }
                List {
                    Section {
                        Picker("This is", selection: $slotID) {
                            Text("Choose a role…").tag(UUID?.none)
                            ForEach(slots) { s in Text(s.roleName).tag(Optional(s.id)) }
                        }
                        Button {
                            if let slotID { save(rect: box, slotID: slotID, replacing: nil) }
                        } label: {
                            HStack { if busy { ProgressView() }; Text("Save tag and remember this look") }
                        }.disabled(slotID == nil || busy || image == nil)
                        if let note { Text(note).font(.caption2).foregroundStyle(.orange) }
                    } header: { Text("New tag") } footer: {
                        Text("Drag on the picture to draw the red box around one character, then choose who it is.")
                    }
                    if !tags.isEmpty {
                        Section("Tags on this shot") {
                            ForEach(tags) { t in tagRow(t) }
                        }
                    }
                }
            }
            .navigationTitle("Tag characters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    func boxes(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
            ForEach(tags) { t in
                Rectangle().stroke(t.confirmed ? Color.green : Color.yellow, lineWidth: 2)
                    .frame(width: max(2, t.w * size.width), height: max(2, t.h * size.height))
                    .offset(x: t.x * size.width, y: t.y * size.height)
            }
            Rectangle().stroke(ZMF.red, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .frame(width: max(2, box.width * size.width), height: max(2, box.height * size.height))
                .offset(x: box.minX * size.width, y: box.minY * size.height)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .gesture(DragGesture(minimumDistance: 2).onChanged { v in
            guard size.width > 0, size.height > 0 else { return }
            let x0 = min(max(0, min(v.startLocation.x, v.location.x) / size.width), 1)
            let x1 = min(max(0, max(v.startLocation.x, v.location.x) / size.width), 1)
            let y0 = min(max(0, min(v.startLocation.y, v.location.y) / size.height), 1)
            let y1 = min(max(0, max(v.startLocation.y, v.location.y) / size.height), 1)
            box = CGRect(x: x0, y: y0, width: max(0.03, x1 - x0), height: max(0.03, y1 - y0))
        })
    }

    @ViewBuilder func tagRow(_ t: RoleTag) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(roleName(t.slotID)).font(.footnote.bold())
                Text(t.confirmed ? "Confirmed" : "Suggested by cast memory · \(Int(t.score * 100))% match").font(.caption2)
                    .foregroundStyle(t.confirmed ? Color.green : Color.yellow)
            }
            Spacer()
            if !t.confirmed {
                Button("Confirm") { save(rect: t.rect, slotID: t.slotID, replacing: t.id) }.buttonStyle(.borderless).disabled(busy)
            }
            Button(t.confirmed ? "Remove" : "Reject", role: .destructive) {
                store.mutateManifestShot(manifestID, shotID) { s in s.roleTags = (s.roleTags ?? []).filter { $0.id != t.id } }
            }.buttonStyle(.borderless)
        }
    }

    /// Saves a confirmed tag and teaches cast memory what this role looks like in this region.
    func save(rect: CGRect, slotID: UUID, replacing: UUID?) {
        guard let cg = image?.cgImage, let crop = CastRecognizer.crop(cg, to: rect) else {
            note = "That box is too small. Draw a bigger one."
            return
        }
        busy = true
        note = nil
        let videoID = store.db.manifests.first { $0.id == manifestID }?.videoID
        Task {
            let features: ([Float]?, [Float]) = await Task.detached(priority: .userInitiated) { () -> ([Float]?, [Float]) in
                (CastRecognizer.featurePrint(crop), CastRecognizer.colorSignature(crop))
            }.value
            if let fp = features.0 {
                let thumb = MediaImporter.saveJPEG(UIImage(cgImage: crop), folder: AppPaths.thumbs, quality: 0.7)
                store.learn(productionID: productionID, slotID: slotID,
                            sample: AppearanceSample(print: fp, color: features.1, thumbFileName: thumb, sourceVideoID: videoID))
            } else {
                note = "Tag saved, but Vision could not read this region, so its look was not remembered."
            }
            store.ensureCharacter(productionID: productionID, slotID: slotID)
            let tag = RoleTag(productionID: productionID, slotID: slotID, x: Double(rect.minX), y: Double(rect.minY),
                              w: Double(rect.width), h: Double(rect.height), confirmed: true, score: 1)
            store.mutateManifestShot(manifestID, shotID) { s in
                var tags = (s.roleTags ?? []).filter { $0.id != replacing && !($0.slotID == slotID && !$0.confirmed) }
                tags.append(tag)
                s.roleTags = tags
            }
            busy = false
        }
    }
}

// MARK: - Who plays who

struct SeriesCastView: View {
    @EnvironmentObject var store: AppStore
    let productionID: UUID

    var body: some View {
        if let p = store.production(productionID) {
            List {
                Section {
                    Button { setAllLocks(true) } label: { Label("Lock the whole cast for this series", systemImage: "lock.fill") }
                    Button { setAllLocks(false) } label: { Label("Unlock all roles", systemImage: "lock.open") }
                } footer: {
                    Text("Every episode of \(p.title) uses this cast list. A locked role keeps its character and actor: the pickers are disabled and auto-casting skips it. Each character's lines are voiced with their actor's voice in every episode.")
                }
                ForEach(p.castSlots) { slot in
                    Section(slot.roleName) { slotRows(p, slot) }
                }
            }
            .navigationTitle("Series cast memory")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("This series no longer exists.")
        }
    }

    @ViewBuilder func slotRows(_ p: Production, _ slot: CastSlot) -> some View {
        let character = store.character(slot.characterID)
        let actor = store.actor(slot.actorID ?? character?.actorID)
        let entry = store.memoryEntry(p.id, slot.id)
        let episodes = p.episodes.filter { e in
            guard let cid = slot.characterID else { return false }
            return e.shots.contains { $0.characterIDs.contains(cid) }
        }
        LabeledContent("Character", value: character?.name ?? "None yet")
        LabeledContent("Played by", value: actor?.fullName ?? "Uncast")
        LabeledContent("Voice", value: actor.map { $0.voice.kind.rawValue } ?? "Default system voice")
        LabeledContent("Locked", value: slot.locked ? "Yes" : "No")
        LabeledContent("Appears in", value: episodes.isEmpty ? "No episodes yet" : episodes.map { "S\($0.season)E\($0.number)" }.joined(separator: ", "))
        if let entry, !entry.samples.isEmpty {
            VStack(alignment: .leading) {
                Text("Remembered looks (\(entry.samples.count))").font(.caption).foregroundStyle(ZMF.muted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(entry.samples) { s in
                            FileImage(url: AppPaths.thumb(s.thumbFileName)).frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
            Button("Forget remembered looks", role: .destructive) { store.forgetSamples(productionID: p.id, slotID: slot.id) }
        } else {
            Text("No remembered look yet. Tag this character on a source shot in the Reality Remake Engine.").font(.caption).foregroundStyle(ZMF.muted)
        }
        if let entry, !entry.history.isEmpty {
            ForEach(entry.history) { h in
                Text("\(h.date.formatted(date: .abbreviated, time: .shortened)): \(h.fromActor) → \(h.toActor)").font(.caption2).foregroundStyle(ZMF.muted)
            }
        }
    }

    func setAllLocks(_ on: Bool) {
        guard var p = store.production(productionID) else { return }
        for i in p.castSlots.indices { p.castSlots[i].locked = on }
        store.update(p)
    }
}
