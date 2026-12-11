import SwiftUI

struct HouseListView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var house = HouseStore.shared
    @State private var title = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                Text("An original reality-competition format: fictional houseguests locked in one house, a Head of House, nominations, a Safety Pass and a weekly eviction vote until a jury crowns a winner. Results are decided as each phase is played — never in advance.")
                    .font(.caption).foregroundStyle(ZMF.muted)
            }
            Section("Seasons") {
                if house.seasons.isEmpty { Text("No seasons yet.").foregroundStyle(ZMF.muted) }
                ForEach(house.seasons) { s in
                    NavigationLink { HouseSeasonView(seasonID: s.id) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.title).font(.headline)
                            Text(s.winner.map { "Winner: \($0)" } ?? "Week \(s.week) · \(s.phase.rawValue) · \(s.active.count) left")
                                .font(.caption).foregroundStyle(ZMF.muted)
                        }
                    }
                    .swipeActions { Button("Delete", role: .destructive) { house.delete(s.id) } }
                }
            }
            Section("New season") {
                TextField("Title (optional)", text: $title)
                Button("Start with 12 original houseguests") {
                    house.newSeason(title: title, guests: HouseSeason.defaultGuests)
                    title = ""
                }
                if store.characters.count >= 4 {
                    Button("Start with my custom characters (\(Swift.min(16, store.characters.count)))") {
                        let guests = store.characters.prefix(16).enumerated().map { i, c in
                            Houseguest(name: c.name, bio: c.personality.isEmpty ? c.archetype : c.personality,
                                       physical: Double.random(in: 0.3...0.9), mental: Double.random(in: 0.3...0.9),
                                       social: Double.random(in: 0.3...0.9), voice: VoiceCasting.voice(index: i))
                        }
                        house.newSeason(title: title, guests: guests)
                        title = ""
                    }
                }
            }
            Section {
                Toggle("Confession Room lines from the on-device language model", isOn: $house.useLanguageModel)
                Toggle("Render each confession in the houseguest's voice", isOn: $house.renderVoices)
                Button("Add lapel mic and mic pack to every custom character") {
                    let n = house.addMicPackToAllCharacters()
                    message = n == 0 ? "Every character already has the mic pack in their wardrobe." : "Added the lapel mic and waistband mic pack to the wardrobe of \(n) characters. Scripts and shot lists will carry it."
                }
            } header: { Text("Production") } footer: {
                Text("Language model: \(Jarvis.availabilityDescription). Voices are Apple system voices (speech synthesis), one per houseguest.")
            }
            Section("Honest status") {
                StatusBadge(status: .implementedNotDeviceTested)
                Text("This simulates the season and writes real scripts, shot lists and voiced confession lines. It does not generate video: no neural video model runs on iPhone in this app. The mic pack is written into every houseguest's wardrobe and every Confession Room scene; you will see it on screen only in footage you film or import.")
                    .font(.caption).foregroundStyle(ZMF.muted)
            }
        }
        .navigationTitle("Isolated House")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Isolated House", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }
}

struct HouseSeasonView: View {
    @EnvironmentObject var voice: VoiceEngine
    @StateObject private var house = HouseStore.shared
    let seasonID: UUID
    @State private var playingWeek = false

    private var season: HouseSeason? { house.seasons.first { $0.id == seasonID } }

    var body: some View {
        List {
            if let s = season {
                Section {
                    LabeledContent("Week", value: "\(s.week)")
                    LabeledContent("Next", value: s.phase.rawValue)
                    if let h = s.hoh { LabeledContent("Head of House", value: h) }
                    if !s.nominees.isEmpty { LabeledContent("Nominated", value: s.nominees.joined(separator: ", ")) }
                    if let w = s.winner { LabeledContent("Winner", value: w).foregroundStyle(.green) }
                    if s.phase != .finished {
                        Button(house.busy ? "Playing…" : "Play: \(s.phase.rawValue)") { Task { await house.advance(seasonID) } }
                            .buttonStyle(.borderedProminent).tint(ZMF.red).disabled(house.busy || playingWeek)
                        Button(playingWeek ? "Playing the week…" : "Play the whole week") { Task { await playWeek() } }
                            .disabled(house.busy || playingWeek)
                    }
                }
                Section("Houseguests") {
                    ForEach(s.guests) { g in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.name).font(.subheadline.bold()).strikethrough(g.evictedWeek != nil)
                                Text(g.bio).font(.caption).foregroundStyle(ZMF.muted)
                            }
                            Spacer()
                            if let w = g.evictedWeek { Text("Out wk \(w)").font(.caption2).foregroundStyle(ZMF.muted) }
                            else if s.hoh == g.name { Text("HoH").font(.caption2.bold()).foregroundStyle(.yellow) }
                            else if s.nominees.contains(g.name) { Text("Nominated").font(.caption2.bold()).foregroundStyle(.red) }
                            Button { voice.preview("Hi, I'm \(g.name).", voice: g.voice) } label: { Image(systemName: "speaker.wave.2") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                let weeks = Array(Set(s.events.map { $0.week })).sorted().reversed()
                ForEach(Array(weeks), id: \.self) { w in
                    Section {
                        ForEach(s.events.filter { $0.week == w }) { e in
                            if let speaker = e.speaker {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Label("\(speaker) — Confession Room", systemImage: "mic.fill").font(.caption.bold())
                                        Spacer()
                                        if let f = e.audioFile {
                                            Button { voice.play(AppPaths.audio.appendingPathComponent(f)) } label: { Image(systemName: "play.circle.fill") }
                                                .buttonStyle(.borderless)
                                        }
                                    }
                                    Text("“\(e.text)”").font(.callout).italic()
                                }
                            } else {
                                Text(e.text).font(.subheadline)
                            }
                        }
                        Button(s.episodeWeeks.contains(w) ? "Update the Week \(w) episode" : "Turn Week \(w) into an episode") {
                            house.makeEpisode(seasonID, week: w)
                        }
                    } header: { Text("Week \(w)") }
                }
            } else {
                Text("This season was deleted.")
            }
        }
        .navigationTitle(season?.title ?? "Isolated House")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Isolated House", isPresented: Binding(get: { house.notice != nil }, set: { if !$0 { house.notice = nil } })) {
            Button("OK") { house.notice = nil }
        } message: { Text(house.notice ?? "") }
    }

    /// Plays phases until the week number changes or the season ends.
    private func playWeek() async {
        guard let start = season?.week else { return }
        playingWeek = true
        defer { playingWeek = false }
        for _ in 0..<6 {
            guard let s = season, s.week == start, s.phase != .finished else { break }
            await house.advance(seasonID)
        }
    }
}
