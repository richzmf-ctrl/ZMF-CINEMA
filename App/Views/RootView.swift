// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Main navigation: 15 destinations (spec §26). Five primary tabs; the rest live in Studio.

import SwiftUI
import ZMFCore

enum Destination: String, CaseIterable, Identifiable, Hashable {
    case home = "Home", productions = "Productions", create = "Create", casting = "Casting", voice = "Voice Studio",
         director = "Director", storyboards = "Storyboards", renderQueue = "Render Queue", transform = "Transform Studio",
         editing = "Editing Studio", sound = "Sound Studio", jarvis = "J.A.R.V.I.S.", zmfPlus = "ZMF+", omniverse = "Omniverse", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .home: "house.fill"; case .productions: "film.stack"; case .create: "plus.rectangle.on.rectangle"
        case .casting: "person.3.sequence.fill"; case .voice: "waveform.and.mic"; case .director: "video.badge.ellipsis"
        case .storyboards: "rectangle.split.3x3"; case .renderQueue: "square.stack.3d.forward.dottedline"; case .transform: "person.and.background.dotted"
        case .editing: "timeline.selection"; case .sound: "music.note.list"; case .jarvis: "brain.head.profile"
        case .zmfPlus: "play.tv.fill"; case .omniverse: "globe.americas.fill"; case .settings: "gearshape.fill"
        }
    }
    @ViewBuilder var view: some View {
        switch self {
        case .home: HomeView()
        case .productions: ProductionsView()
        case .create: CreateProductionView()
        case .casting: CastingView()
        case .voice: VoiceStudioView()
        case .director: DirectorView()
        case .storyboards: StoryboardsView()
        case .renderQueue: RenderQueueView()
        case .transform: TransformStudioView()
        case .editing: EditingStudioView()
        case .sound: SoundStudioView()
        case .jarvis: JarvisView()
        case .zmfPlus: ZMFPlusView()
        case .omniverse: OmniverseView()
        case .settings: SettingsView()
        }
    }
}

final class Navigator: ObservableObject {
    @Published var tab: Int = 0
    @Published var studioPath: [Destination] = []
    func open(_ d: Destination) {
        switch d {
        case .home: tab = 0
        case .productions: tab = 1
        case .jarvis: tab = 3
        case .zmfPlus: tab = 4
        default: tab = 2; studioPath = [d]
        }
    }
}

struct RootView: View {
    @StateObject private var nav = Navigator()
    var body: some View {
        TabView(selection: $nav.tab) {
            NavigationStack { HomeView() }.tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            NavigationStack { ProductionsView() }.tabItem { Label("Productions", systemImage: "film.stack") }.tag(1)
            NavigationStack(path: $nav.studioPath) {
                StudioHubView().navigationDestination(for: Destination.self) { $0.view }
            }.tabItem { Label("Studio", systemImage: "square.grid.3x3.fill") }.tag(2)
            NavigationStack { JarvisView() }.tabItem { Label("J.A.R.V.I.S.", systemImage: "brain.head.profile") }.tag(3)
            NavigationStack { ZMFPlusView() }.tabItem { Label("ZMF+", systemImage: "play.tv.fill") }.tag(4)
        }
        .environmentObject(nav)
        .environmentObject(ProductionDirector.shared)
    }
}

struct StudioHubView: View {
    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 12)]
    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(Destination.allCases) { d in
                    NavigationLink(value: d) {
                        VStack(spacing: 8) {
                            Image(systemName: d.icon).font(.title2).foregroundStyle(Theme.goldGradient)
                            Text(d.rawValue).font(.caption.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(.white)
                        }.frame(maxWidth: .infinity, minHeight: 86).panel()
                    }.accessibilityLabel(d.rawValue)
                }
            }.padding()
        }
        .studioBackground()
        .navigationTitle("Studio")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { OfflineIndicator() } }
    }
}

/// Shared "current production" picker used by department screens.
struct ProductionPicker: View {
    @EnvironmentObject var store: StudioStore
    @Binding var selection: String
    var body: some View {
        Picker("Production", selection: $selection) {
            Text("Choose production").tag("")
            ForEach(store.productions) { p in Text(p.title).tag(p.id.uuidString) }
        }.pickerStyle(.menu).tint(Theme.goldLight)
    }
}

struct EmptyState: View {
    let icon: String; let title: String; let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.goldGradient)
            Text(title).font(Theme.title(20)).foregroundStyle(Theme.goldLight)
            Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(30).frame(maxWidth: .infinity)
    }
}

extension StudioStore {
    func current(_ idString: String) -> Production? { UUID(uuidString: idString).flatMap { production($0) } }
}
