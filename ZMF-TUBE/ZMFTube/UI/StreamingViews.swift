import SwiftUI
import UIKit
import AVKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var showImport = false

    var continueWatching: [VideoItem] {
        store.db.history.compactMap { r in store.video(r.videoID).flatMap { v in (v.duration > 0 && r.position < v.duration - 3 && r.position > 1) ? v : nil } }
    }
    var myStreet: [VideoItem] {
        let ids = Set(store.db.productions.filter { $0.kind == .myStreet }.map { $0.id })
        return store.releasedVideos.filter { $0.productionID.map { ids.contains($0) } ?? false }
    }
    var creatorVideos: [VideoItem] {
        store.releasedVideos.filter { v in store.channel(v.channelID)?.isAICreator ?? false }
    }
    var recent: [VideoItem] { store.releasedVideos.filter { !$0.isShort } }
    var shorts: [VideoItem] { store.releasedVideos.filter { $0.isShort } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if store.releasedVideos.isEmpty {
                        emptyState
                    }
                    if !continueWatching.isEmpty { row("Continue watching", continueWatching) }
                    if !myStreet.isEmpty { row("MyStreet: Live Action", myStreet) }
                    if !shorts.isEmpty { shortsRow }
                    if !creatorVideos.isEmpty { row("From ZMF creators", creatorVideos) }
                    if !recent.isEmpty {
                        SectionTitle(title: "Recommended for you", subtitle: "Ranked locally from your watch history — no tracking")
                        LazyVStack(spacing: 20) {
                            ForEach(ranked(recent)) { v in
                                NavigationLink(value: v) { VideoCard(video: v) }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal)
                    }
                }.padding(.vertical)
            }
            .background(ZMF.black)
            .navigationTitle("ZMF TUBE")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { NotificationsView() } label: {
                        Image(systemName: store.db.notifications.contains(where: { !$0.read }) ? "bell.badge.fill" : "bell")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showImport = true } label: { Image(systemName: "square.and.arrow.down") }
                }
            }
            .navigationDestination(for: VideoItem.self) { PlayerView(videoID: $0.id) }
            .navigationDestination(for: Channel.self) { ChannelView(channelID: $0.id) }
            .sheet(isPresented: $showImport) { ImportVideoView() }
        }
    }

    /// Local recommendation: boost channels and categories you've watched recently.
    func ranked(_ vids: [VideoItem]) -> [VideoItem] {
        var channelScore: [UUID: Double] = [:]
        for (i, r) in store.db.history.prefix(50).enumerated() {
            if let c = store.video(r.videoID)?.channelID { channelScore[c, default: 0] += 1.0 / Double(i + 1) }
        }
        return vids.sorted { a, b in
            let sa = (a.channelID.flatMap { channelScore[$0] } ?? 0) + (a.liked ? 0.5 : 0) - (a.localPlays > 0 ? 0.3 : 0)
            let sb = (b.channelID.flatMap { channelScore[$0] } ?? 0) + (b.liked ? 0.5 : 0) - (b.localPlays > 0 ? 0.3 : 0)
            return sa == sb ? a.createdAt > b.createdAt : sa > sb
        }
    }

    func row(_ title: String, _ vids: [VideoItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(vids) { v in
                        NavigationLink(value: v) { VideoCard(video: v, compact: true).frame(width: 250) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    var shortsRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Shorts")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(shorts) { v in
                        NavigationLink { ShortsView(startID: v.id) } label: {
                            FileImage(url: AppPaths.thumb(v.thumbnailFileName))
                                .frame(width: 130, height: 230).clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .bottomLeading) {
                                    Text(v.title).font(.caption.bold()).lineLimit(2).padding(8)
                                }
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "play.rectangle.on.rectangle.fill").font(.system(size: 48)).foregroundStyle(ZMF.red)
            Text("Your network is ready").font(.title2.bold())
            Text("Import a video you own or are authorized to use, film something new, or start a production in Create. Nothing is shown here until it really exists.")
                .font(.footnote).foregroundStyle(ZMF.muted).multilineTextAlignment(.center)
            Button("Import or film a video") { showImport = true }.buttonStyle(.borderedProminent)
        }
        .padding(24).frame(maxWidth: .infinity)
        .background(ZMF.card, in: RoundedRectangle(cornerRadius: 16)).padding(.horizontal)
    }
}

// MARK: - Import

struct ImportVideoView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var title = ""
    @State private var source = ""
    @State private var rights: RightsStatus = .ownedOriginal
    @State private var visibility: Visibility = .published
    @State private var youtubeURL = ""
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Details (applied to the next import)") {
                    TextField("Title (optional)", text: $title)
                    TextField("Source / credit", text: $source)
                    Picker("Rights", selection: $rights) { ForEach(RightsStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    Picker("Visibility", selection: $visibility) { ForEach(Visibility.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                }
                Section("Import video") {
                    PhotosPicker(selection: $pickerItem, matching: .videos) { Label("From Photos", systemImage: "photo.on.rectangle") }
                    Button { showFiles = true } label: { Label("From Files (MP4, MOV, M4V; MKV/WebM/AVI stored if not playable)", systemImage: "folder") }
                    Button { showCamera = true } label: { Label("Film with iPhone camera", systemImage: "video.fill") }
                }
                Section {
                    TextField("https://www.youtube.com/watch?v=…", text: $youtubeURL).keyboardType(.URL).textInputAutocapitalization(.never)
                    Button("Add as reference link") { addReference() }.disabled(URL(string: youtubeURL)?.host == nil)
                } header: { Text("YouTube reference link") } footer: {
                    Text("Reference links are saved as links only. ZMF TUBE does not download from YouTube or bypass DRM — import an authorized local copy to analyze or adapt footage.")
                }
                if busy { HStack { ProgressView(); Text("Importing…") } }
                if let message { Text(message).font(.footnote) }
            }
            .navigationTitle("Import")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    busy = true
                    defer { busy = false; pickerItem = nil }
                    do {
                        guard let movie = try await item.loadTransferable(type: MovieFile.self) else { message = "Could not read that video."; return }
                        await finish(movie.url, origin: .imported, move: true)
                    } catch { message = error.localizedDescription }
                }
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: MediaImporter.videoTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    Task { busy = true; for u in urls { await finish(u, origin: .imported, move: false) }; busy = false }
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraRecorder { url in
                    showCamera = false
                    if let url { Task { busy = true; await finish(url, origin: .filmed, move: true); busy = false } }
                }.ignoresSafeArea()
            }
        }
    }

    func finish(_ url: URL, origin: VideoOrigin, move: Bool) async {
        var p = Provenance()
        p.source = source.isEmpty ? (origin == .filmed ? "Filmed on this iPhone" : url.lastPathComponent) : source
        p.rights = origin == .filmed ? .ownedOriginal : rights
        do {
            let v = try await MediaImporter.importVideo(from: url, title: title.isEmpty ? nil : title, origin: origin,
                                                        provenance: p, visibility: visibility, move: move)
            message = v.playbackSupported ? "Imported “\(v.title)”." : "Stored “\(v.title)”, but iOS cannot decode this container for playback. Convert it to MP4/MOV."
            title = ""
        } catch { message = "Import failed: \(error.localizedDescription)" }
    }

    func addReference() {
        var v = VideoItem(title: title.isEmpty ? "Reference: \(URL(string: youtubeURL)?.host ?? "link")" : title)
        v.externalURL = youtubeURL
        v.origin = .reference
        v.provenance = Provenance(source: youtubeURL, rights: .referenceOnly, notes: "External link only")
        v.visibility = .privateVideo
        v.playbackSupported = false
        v.channelID = store.ownerChannel?.id
        store.db.videos.insert(v, at: 0)
        youtubeURL = ""
        message = "Reference link saved to Library → References."
    }
}

// MARK: - Player

struct PlayerView: View {
    @EnvironmentObject var store: AppStore
    let videoID: UUID
    @State private var player: AVPlayer?
    @State private var newComment = ""
    @State private var showPlaylists = false
    @State private var shareURL: URL?
    @State private var saveNote: String?

    var video: VideoItem? { store.video(videoID) }

    var body: some View {
        ScrollView {
            if let v = video {
                VStack(alignment: .leading, spacing: 14) {
                    playerArea(v)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(v.title).font(.title3.bold())
                        HStack(spacing: 6) {
                            Pill(text: v.origin.rawValue, color: v.origin == .generated ? .purple : ZMF.card2)
                            Pill(text: v.visibility.rawValue, color: ZMF.card2)
                            if let s = v.season, let e = v.episode { Pill(text: "S\(s) · E\(e)", color: ZMF.card2) }
                        }
                        Text("\(v.localPlays) local plays · \(v.createdAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(ZMF.muted)
                    }.padding(.horizontal)
                    actions(v)
                    if let ch = store.channel(v.channelID) {
                        NavigationLink { ChannelView(channelID: ch.id) } label: {
                            HStack {
                                InitialsAvatar(name: ch.name, hex: ch.colorHex)
                                VStack(alignment: .leading) {
                                    Text(ch.name).bold()
                                    Text(ch.isAICreator ? "Fictional AI creator" : ch.handle).font(.caption).foregroundStyle(ZMF.muted)
                                }
                                Spacer()
                                Button(store.db.subscriptions.contains(ch.id) ? "Subscribed" : "Subscribe") { store.toggleSubscription(ch.id) }
                                    .buttonStyle(.bordered)
                            }
                        }.buttonStyle(.plain).padding(.horizontal)
                    }
                    if !v.details.isEmpty { Text(v.details).font(.footnote).padding(.horizontal) }
                    provenance(v)
                    comments(v)
                }
            } else {
                Text("This video was deleted.").padding()
            }
        }
        .background(ZMF.black)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: setup)
        .onDisappear(perform: teardown)
        .sheet(isPresented: $showPlaylists) { PlaylistPicker(videoID: videoID) }
        .sheet(item: Binding(get: { shareURL.map { IdentURL(url: $0) } }, set: { shareURL = $0?.url })) { s in ShareSheet(items: [s.url]) }
    }

    @ViewBuilder func playerArea(_ v: VideoItem) -> some View {
        if let player, v.playbackSupported {
            VideoPlayer(player: player).aspectRatio(v.width > 0 && v.height > 0 ? v.width / v.height : 16 / 9, contentMode: .fit)
                .frame(maxHeight: 520)
        } else if let link = v.externalURL, let url = URL(string: link) {
            VStack(spacing: 10) {
                Image(systemName: "link").font(.largeTitle)
                Text("External reference — not stored on this iPhone").font(.footnote)
                Link("Open link", destination: url).buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity).frame(height: 220).background(ZMF.card)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange)
                Text("iOS cannot play this container. Convert it to MP4 or MOV.").font(.footnote)
            }.frame(maxWidth: .infinity).frame(height: 220).background(ZMF.card)
        }
    }

    func actions(_ v: VideoItem) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                Button { var x = v; x.liked.toggle(); store.update(x) } label: {
                    Label(v.liked ? "Liked" : "Like", systemImage: v.liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                }
                Button { store.toggleWatchLater(v.id) } label: {
                    Label("Watch later", systemImage: store.db.watchLater.contains(v.id) ? "clock.fill" : "clock")
                }
                Button { showPlaylists = true } label: { Label("Save", systemImage: "text.badge.plus") }
                if let u = AppPaths.media(v.fileName) {
                    Button { shareURL = u } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    Button {
                        Task { saveNote = await Assembler.saveToPhotos(u) ? "Saved to Photos" : "Photos access denied" }
                    } label: { Label(saveNote ?? "Save to Photos", systemImage: "photo") }
                }
                Menu {
                    ForEach(Visibility.allCases, id: \.self) { vis in
                        Button(vis.rawValue) { var x = v; x.visibility = vis; if vis == .scheduled && x.releaseDate == nil { x.releaseDate = Date().addingTimeInterval(86400) }; store.update(x) }
                    }
                } label: { Label("Visibility", systemImage: "eye") }
            }
            .buttonStyle(.bordered).font(.footnote).padding(.horizontal)
        }
    }

    func provenance(_ v: VideoItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Provenance").font(.caption.bold())
            Text("Source: \(v.provenance.source.isEmpty ? "—" : v.provenance.source)").font(.caption2)
            Text("Rights: \(v.provenance.rights.rawValue)").font(.caption2)
            if v.origin == .generated || v.origin == .composited { Text("Contains synthetic media.").font(.caption2).foregroundStyle(.orange) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(ZMF.card, in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal)
    }

    func comments(_ v: VideoItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Local comments").font(.headline)
            HStack {
                TextField("Add a private note or comment", text: $newComment).textFieldStyle(.roundedBorder)
                Button("Post") {
                    store.db.comments.append(Comment(videoID: v.id, author: store.db.settings.ownerName, text: newComment))
                    newComment = ""
                }.disabled(newComment.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(Array(store.db.comments.filter { $0.videoID == v.id }.reversed())) { c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.author).font(.caption.bold())
                    Text(c.text).font(.footnote)
                }
            }
        }.padding(.horizontal).padding(.bottom, 30)
    }

    func setup() {
        guard player == nil, let v = video, let u = AppPaths.media(v.fileName), v.playbackSupported else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        let p = AVPlayer(url: u)
        if let r = store.db.history.first(where: { $0.videoID == v.id }), r.position > 1, r.position < v.duration - 3 {
            p.seek(to: CMTime(seconds: r.position, preferredTimescale: 600))
        }
        player = p
        store.countPlay(v.id)
        p.play()
    }

    func teardown() {
        guard let p = player else { return }
        let pos = p.currentTime().seconds
        p.pause()
        store.recordWatch(videoID, position: pos.isFinite ? pos : 0)
    }
}

struct IdentURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct PlaylistPicker: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let videoID: UUID
    @State private var newName = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New playlist", text: $newName)
                        Button("Create") { store.db.playlists.append(Playlist(name: newName, videoIDs: [videoID])); newName = "" }
                            .disabled(newName.isEmpty)
                    }
                }
                ForEach(store.db.playlists) { pl in
                    Button {
                        if let i = store.db.playlists.firstIndex(where: { $0.id == pl.id }) {
                            if pl.videoIDs.contains(videoID) { store.db.playlists[i].videoIDs.removeAll { $0 == videoID } }
                            else { store.db.playlists[i].videoIDs.append(videoID) }
                        }
                    } label: {
                        HStack { Text(pl.name); Spacer(); if pl.videoIDs.contains(videoID) { Image(systemName: "checkmark") } }
                    }
                }
            }
            .navigationTitle("Save to playlist")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

// MARK: - Shorts

struct ShortsView: View {
    @EnvironmentObject var store: AppStore
    var startID: UUID?
    @State private var current: UUID?

    var shorts: [VideoItem] { store.releasedVideos.filter { $0.isShort && $0.playbackSupported } }

    var body: some View {
        Group {
            if shorts.isEmpty {
                ContentUnavailableView("No Shorts yet", systemImage: "rectangle.portrait.on.rectangle.portrait",
                                       description: Text("Vertical videos under 60 seconds appear here."))
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(shorts) { v in
                            ShortPlayerCell(video: v, active: current == v.id)
                                .containerRelativeFrame([.horizontal, .vertical])
                                .id(v.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .ignoresSafeArea()
            }
        }
        .background(.black)
        .onAppear { current = startID ?? shorts.first?.id }
    }
}

struct ShortPlayerCell: View {
    @EnvironmentObject var store: AppStore
    let video: VideoItem
    let active: Bool
    @State private var player: AVPlayer?
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let player { VideoPlayer(player: player) } else { FileImage(url: AppPaths.thumb(video.thumbnailFileName), contentMode: .fit) }
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title).font(.headline)
                if let ch = store.channel(video.channelID) { Text(ch.name).font(.caption) }
            }.padding().padding(.bottom, 40)
        }
        .onChange(of: active) { _, isActive in if isActive { start() } else { stop() } }
        .onAppear { if active { start() } }
        .onDisappear { stop() }
    }
    func start() {
        if player == nil, let u = AppPaths.media(video.fileName) { player = AVPlayer(url: u) }
        player?.seek(to: .zero)
        player?.play()
        store.countPlay(video.id)
    }
    func stop() { player?.pause() }
}

// MARK: - Discover

struct DiscoverView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var category: ContentCategory?

    var results: [VideoItem] {
        let q = query.lowercased()
        return store.releasedVideos.filter { v in
            q.isEmpty || v.title.lowercased().contains(q) || v.details.lowercased().contains(q) || (store.channel(v.channelID)?.name.lowercased().contains(q) ?? false)
        }
    }
    var channels: [Channel] {
        store.db.channels.filter { c in
            (category == nil || c.interests.contains { $0.category == category }) &&
            (query.isEmpty || c.name.lowercased().contains(query.lowercased()) || c.bio.lowercased().contains(query.lowercased()))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            chip("All", selected: category == nil) { category = nil }
                            ForEach(ContentCategory.allCases) { c in chip(c.rawValue, selected: category == c) { category = c } }
                        }.padding(.horizontal)
                    }
                    NavigationLink { ShortsView() } label: {
                        Label("Watch Shorts", systemImage: "play.rectangle.on.rectangle").frame(maxWidth: .infinity).padding()
                            .background(ZMF.card, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).padding(.horizontal)
                    SectionTitle(title: "Creators", subtitle: "Launch-pack creators are fictional AI personas")
                    ForEach(channels) { c in
                        NavigationLink(value: c) { ChannelRow(channel: c) }.buttonStyle(.plain).padding(.horizontal)
                    }
                    if !query.isEmpty || category == nil {
                        SectionTitle(title: query.isEmpty ? "All videos" : "Results")
                        if results.isEmpty { Text("No videos match.").foregroundStyle(ZMF.muted).padding(.horizontal) }
                        ForEach(results) { v in
                            NavigationLink(value: v) { VideoCard(video: v) }.buttonStyle(.plain).padding(.horizontal)
                        }
                    }
                }.padding(.vertical)
            }
            .background(ZMF.black)
            .navigationTitle("Discover")
            .searchable(text: $query, prompt: "Search videos and creators")
            .navigationDestination(for: VideoItem.self) { PlayerView(videoID: $0.id) }
            .navigationDestination(for: Channel.self) { ChannelView(channelID: $0.id) }
        }
    }

    func chip(_ t: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                .background(selected ? Color.white : ZMF.card2, in: Capsule())
                .foregroundStyle(selected ? Color.black : Color.white)
        }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var store: AppStore
    let channel: Channel
    var body: some View {
        HStack(spacing: 12) {
            InitialsAvatar(name: channel.name, hex: channel.colorHex, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text(channel.name).bold(); if channel.isAICreator { Pill(text: "AI", color: .purple) } }
                Text(channel.bio).font(.caption).foregroundStyle(ZMF.muted).lineLimit(2)
            }
            Spacer()
        }
        .padding(10).background(ZMF.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Channel

struct ChannelView: View {
    @EnvironmentObject var store: AppStore
    let channelID: UUID
    var body: some View {
        ScrollView {
            if let c = store.channel(channelID) {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(colors: [Color(hex: c.colorHex), ZMF.black], startPoint: .top, endPoint: .bottom).frame(height: 140)
                        if !c.bannerGenerated { Text("Banner not generated").font(.caption2).foregroundStyle(.white.opacity(0.6)).padding(6) }
                    }
                    HStack(spacing: 12) {
                        InitialsAvatar(name: c.name, hex: c.colorHex, size: 72)
                        VStack(alignment: .leading) {
                            Text(c.name).font(.title2.bold())
                            Text(c.handle).font(.caption).foregroundStyle(ZMF.muted)
                            if c.isAICreator { Text("Fictional AI creator · not a real person").font(.caption2).foregroundStyle(.purple) }
                        }
                        Spacer()
                        Button(store.db.subscriptions.contains(c.id) ? "Subscribed" : "Subscribe") { store.toggleSubscription(c.id) }
                            .buttonStyle(.borderedProminent)
                    }.padding(.horizontal)
                    Text(c.bio).font(.footnote).padding(.horizontal)
                    if !c.personality.isEmpty { Text("Personality: \(c.personality)").font(.caption).foregroundStyle(ZMF.muted).padding(.horizontal) }
                    if c.isAICreator {
                        NavigationLink { CreatorDetailView(channelID: c.id) } label: { Label("Open in Creator Studio", systemImage: "slider.horizontal.3") }
                            .padding(.horizontal)
                    }
                    let vids = store.releasedVideos.filter { $0.channelID == c.id }
                    SectionTitle(title: "Videos", subtitle: vids.isEmpty ? "No released videos yet — nothing is faked." : nil)
                    ForEach(vids) { v in
                        NavigationLink { PlayerView(videoID: v.id) } label: { VideoCard(video: v) }.buttonStyle(.plain).padding(.horizontal)
                    }
                }
            }
        }
        .background(ZMF.black)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Subscriptions

struct SubscriptionsView: View {
    @EnvironmentObject var store: AppStore
    var subs: [Channel] { store.db.subscriptions.compactMap { store.channel($0) } }
    var vids: [VideoItem] { store.releasedVideos.filter { v in v.channelID.map { store.db.subscriptions.contains($0) } ?? false } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(subs) { c in
                                NavigationLink(value: c) {
                                    VStack { InitialsAvatar(name: c.name, hex: c.colorHex, size: 56); Text(c.name).font(.caption2).lineLimit(1) }.frame(width: 72)
                                }.buttonStyle(.plain)
                            }
                        }.padding(.horizontal)
                    }
                    let upcoming = store.db.videos.filter { $0.visibility == .scheduled && !$0.isReleased && ($0.channelID.map { store.db.subscriptions.contains($0) } ?? false) }
                    if !upcoming.isEmpty {
                        SectionTitle(title: "Upcoming premieres")
                        ForEach(upcoming) { v in
                            HStack {
                                FileImage(url: AppPaths.thumb(v.thumbnailFileName)).frame(width: 110, height: 62).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading) {
                                    Text(v.title).font(.footnote.bold()).lineLimit(2)
                                    Text("Premieres \((v.releaseDate ?? Date()).formatted(date: .abbreviated, time: .shortened))").font(.caption2).foregroundStyle(ZMF.red)
                                }
                            }.padding(.horizontal)
                        }
                    }
                    SectionTitle(title: "Latest")
                    if vids.isEmpty { Text("No uploads from your subscriptions yet.").foregroundStyle(ZMF.muted).padding(.horizontal) }
                    ForEach(vids) { v in NavigationLink(value: v) { VideoCard(video: v) }.buttonStyle(.plain).padding(.horizontal) }
                }.padding(.vertical)
            }
            .background(ZMF.black)
            .navigationTitle("Subscriptions")
            .navigationDestination(for: VideoItem.self) { PlayerView(videoID: $0.id) }
            .navigationDestination(for: Channel.self) { ChannelView(channelID: $0.id) }
        }
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject var store: AppStore
    @State private var showImport = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showImport = true } label: { Label("Import, film or add a reference link", systemImage: "plus.square.on.square") }
                }
                Section("Collections") {
                    NavigationLink { VideoListView(title: "History", ids: store.db.history.map { $0.videoID }) } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                    NavigationLink { VideoListView(title: "Watch later", ids: store.db.watchLater) } label: { Label("Watch later", systemImage: "clock") }
                    NavigationLink { VideoListView(title: "Liked", ids: store.db.videos.filter { $0.liked }.map { $0.id }) } label: { Label("Liked videos", systemImage: "hand.thumbsup") }
                    NavigationLink { VideoListView(title: "References", ids: store.db.videos.filter { $0.origin == .reference }.map { $0.id }) } label: { Label("External references", systemImage: "link") }
                    NavigationLink { Protected(reason: "Private productions are protected.") { VideoListView(title: "All my videos", ids: store.db.videos.filter { $0.origin != .reference }.map { $0.id }, allowDelete: true) } } label: { Label("All my videos (incl. private)", systemImage: "lock.rectangle.stack") }
                    NavigationLink { EpisodeCollectionsView() } label: { Label("Episode collections", systemImage: "film.stack") }
                }
                Section("Playlists") {
                    if store.db.playlists.isEmpty { Text("Save a video to create a playlist.").foregroundStyle(ZMF.muted) }
                    ForEach(store.db.playlists) { p in
                        NavigationLink { VideoListView(title: p.name, ids: p.videoIDs) } label: { Label("\(p.name) (\(p.videoIDs.count))", systemImage: "music.note.list") }
                    }.onDelete { store.db.playlists.remove(atOffsets: $0) }
                }
            }
            .navigationTitle("Library")
            .sheet(isPresented: $showImport) { ImportVideoView() }
        }
    }
}

struct VideoListView: View {
    @EnvironmentObject var store: AppStore
    let title: String
    let ids: [UUID]
    var allowDelete = false
    var body: some View {
        List {
            let vids = ids.compactMap { store.video($0) }
            if vids.isEmpty { Text("Nothing here yet.").foregroundStyle(ZMF.muted) }
            ForEach(vids) { v in
                NavigationLink { PlayerView(videoID: v.id) } label: {
                    HStack {
                        FileImage(url: AppPaths.thumb(v.thumbnailFileName)).frame(width: 110, height: 62).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(v.title).font(.footnote.bold()).lineLimit(2)
                            Text("\(v.origin.rawValue) · \(v.visibility.rawValue)").font(.caption2).foregroundStyle(ZMF.muted)
                        }
                    }
                }
                .swipeActions {
                    if allowDelete { Button("Delete", role: .destructive) { store.deleteVideo(v) } }
                }
            }
        }
        .navigationTitle(title)
    }
}

struct EpisodeCollectionsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            ForEach(store.db.productions) { p in
                Section(p.title) {
                    let seasons = Set(p.episodes.map { $0.season }).sorted()
                    ForEach(seasons, id: \.self) { s in
                        ForEach(p.episodes.filter { $0.season == s }.sorted { $0.number < $1.number }) { e in
                            if let v = store.video(e.exportedVideoID) {
                                NavigationLink { PlayerView(videoID: v.id) } label: { Text("S\(s)E\(e.number) · \(e.title)") }
                            } else {
                                Text("S\(s)E\(e.number) · \(e.title) — not exported yet").foregroundStyle(ZMF.muted)
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Episode collections")
    }
}

struct NotificationsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        List {
            if store.db.notifications.isEmpty { Text("No notifications.").foregroundStyle(ZMF.muted) }
            ForEach(store.db.notifications) { n in
                VStack(alignment: .leading, spacing: 3) {
                    Text(n.title).font(.subheadline.bold())
                    Text(n.body).font(.caption)
                    Text(n.date.formatted()).font(.caption2).foregroundStyle(ZMF.muted)
                }
            }
        }
        .navigationTitle("Notifications")
        .onAppear { for i in store.db.notifications.indices { store.db.notifications[i].read = true } }
    }
}
