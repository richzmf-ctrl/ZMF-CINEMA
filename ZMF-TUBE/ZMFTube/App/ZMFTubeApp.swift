import SwiftUI
import UIKit

@main
struct ZMFTubeApp: App {
    @StateObject private var store = AppStore.shared
    @StateObject private var runner = JobRunner.shared
    @StateObject private var voice = VoiceEngine.shared
    @StateObject private var models = ModelStore.shared
    @Environment(\.scenePhase) private var phase

    init() {
        JobRunner.registerBackgroundTask()
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(runner)
                .environmentObject(voice)
                .environmentObject(models)
                .preferredColorScheme(.dark)
                .tint(ZMF.red)
        }
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .background:
                store.unlocked = false
                runner.scheduleBackgroundIfNeeded()
                SMPStore.shared.appDidEnterBackground()
            case .active:
                runner.kick()
                SMPStore.shared.appDidBecomeActive()
            default: break
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @State private var tab = 0
    @State private var openResult: String?

    var body: some View {
        TabView(selection: $tab) {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }.tag(0)
            DiscoverView().tabItem { Label("Discover", systemImage: "safari") }.tag(1)
            CreateHubView().tabItem { Label("Create", systemImage: "plus.circle.fill") }.tag(2)
            SubscriptionsView().tabItem { Label("Subscriptions", systemImage: "rectangle.stack.badge.play") }.tag(3)
            LibraryView().tabItem { Label("Library", systemImage: "play.square.stack") }.tag(4)
        }
        .fullScreenCover(isPresented: Binding(get: { !store.db.settings.onboarded }, set: { _ in })) {
            WelcomeView()
        }
        // A PDF or EPUB opened from Files / the Share Sheet lands here.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            Task {
                let r = await store.importBook(from: url)
                openResult = r.ok ? r.message + " Find it in Create → Book to Screenplay." : r.message
                if r.ok { tab = 2 }
            }
        }
        .alert("Book import", isPresented: Binding(get: { openResult != nil }, set: { if !$0 { openResult = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(openResult ?? "") }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var name = "ZMF Studios"
    @State private var lock = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    RoundedRectangle(cornerRadius: 10).fill(ZMF.red).frame(width: 52, height: 38)
                        .overlay(Image(systemName: "play.fill").foregroundStyle(.white))
                    Text("ZMF TUBE").font(.largeTitle.weight(.black))
                }
                Text("AI Creator Network · v0.1.1").font(.headline).foregroundStyle(ZMF.muted)
                Text("Everything runs on this iPhone. Your family tree, actors, voices and productions stay local. The internet is only used when you choose to download model weights.")
                    .font(.callout)
                VStack(alignment: .leading, spacing: 8) {
                    Text("What works in this build").font(.headline)
                    Text("• Streaming network, import, playback, library\n• Scene detection, Vision analysis, on-device transcription\n• WorldFamilyTree GEDCOM import and casting\n• Custom characters (no family tree needed)\n• Digital actors with Appearance, Voice and Performance DNA\n• On-device JARVIS (Apple Intelligence, iOS 26)\n• Dialogue rendering, episode assembly, MP4 export")
                        .font(.footnote)
                    Text("Not in this build").font(.headline).padding(.top, 6)
                    Text("• Neural video generation (no model fits an iPhone with a verified runtime yet)\n• Reference-audio voice cloning, lip sync, AI headshots\nThese are clearly marked as unavailable everywhere in the app.")
                        .font(.footnote).foregroundStyle(.orange)
                }
                .padding().background(ZMF.card, in: RoundedRectangle(cornerRadius: 14))
                TextField("Your studio name", text: $name).textFieldStyle(.roundedBorder)
                Toggle("Protect sensitive areas with Face ID", isOn: $lock)
                Button {
                    store.db.settings.ownerName = name
                    store.db.settings.faceIDLock = lock
                    if var owner = store.ownerChannel { owner.name = name; store.update(owner) }
                    store.db.settings.onboarded = true
                    LocalNotifier.requestAuthorization()
                } label: {
                    Text("Enter ZMF TUBE").bold().frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(ZMF.red)
            }
            .padding()
        }
        .background(ZMF.black)
    }
}
