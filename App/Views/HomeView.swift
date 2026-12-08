// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import ZMFCore

struct HomeView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var device: DeviceMonitor
    @EnvironmentObject var queue: RenderQueue
    @EnvironmentObject var nav: Navigator
    @AppStorage("currentProduction") private var currentID = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("ZMF HOLLYWOOD STUDIOS").font(.caption.weight(.heavy)).tracking(4).foregroundStyle(Theme.gold)
                    Text("Mago Mobile Edition").font(Theme.title(30)).foregroundStyle(Theme.goldGradient)
                    Text("V0.1.0 · The Mobile Filmmaking Revolution").font(.caption).foregroundStyle(.secondary)
                    OfflineIndicator().padding(.top, 4)
                }.padding(.top, 8)

                readiness
                deviceCard

                if let p = store.current(currentID) ?? store.productions.first {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Now in production", subtitle: p.format.rawValue + " · " + p.status.rawValue)
                        NavigationLink { ProductionDetailView(productionID: p.id) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.title).font(.headline).foregroundStyle(.white)
                                    Text(p.synopsis.isEmpty ? p.sourcePrompt : p.synopsis).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                                    ProgressView(value: p.pipeline.progress).tint(Theme.gold)
                                }
                                Image(systemName: "chevron.right").foregroundStyle(Theme.gold)
                            }
                        }
                    }.panel()
                }

                Button { nav.open(.create) } label: { Label("New Production", systemImage: "plus") }.buttonStyle(GoldButtonStyle())
                HStack {
                    Button { nav.open(.casting) } label: { Label("Casting", systemImage: "person.3") }.buttonStyle(GoldButtonStyle(prominent: false))
                    Button { nav.open(.renderQueue) } label: { Label("Queue (\(queue.jobs.filter { $0.state == .queued || $0.state == .running }.count))", systemImage: "square.stack.3d.forward.dottedline") }.buttonStyle(GoldButtonStyle(prominent: false))
                }
            }.padding()
        }
        .studioBackground()
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
    }

    var readiness: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "On-device AI readiness", subtitle: "Install once, then everything runs in Airplane Mode.")
            row("J.A.R.V.I.S. language model", models.activeLanguageModel?.name)
            row("Image generation", models.imageModel?.name)
            row("Voice cloning", models.voiceModel?.name)
            row("Standard speech / segmentation", "Built into iOS")
            NavigationLink { ModelCenterView() } label: { Label("Open Model Center", systemImage: "cpu") }.font(.callout.weight(.semibold))
        }.panel()
    }

    func row(_ title: String, _ value: String?) -> some View {
        HStack {
            Image(systemName: value == nil ? "circle.dashed" : "checkmark.seal.fill").foregroundStyle(value == nil ? .orange : .green)
            VStack(alignment: .leading) {
                Text(title).font(.subheadline)
                Text(value ?? "Not installed").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }.accessibilityElement(children: .combine)
    }

    var deviceCard: some View {
        let c = device.conditions
        return VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "Device", subtitle: "Measured, refreshed every 2 s")
            HStack {
                stat("Thermal", device.thermalLabel)
                stat("App memory free", "\(Int(c.availableMemoryMB)) MB")
                stat("Storage", "\(Int(c.freeStorageMB / 1024)) GB")
            }
            HStack {
                stat("Battery", c.batteryLevel.map { "\(Int($0 * 100))%" } ?? "—")
                stat("Power", c.charging ? "Charging" : (c.lowPowerMode ? "Low Power" : "Battery"))
                stat("Production Mode", device.productionMode ? "On" : "Off")
            }
            if let w = queue.waitingReason { Label(w, systemImage: "pause.circle").font(.caption).foregroundStyle(.orange) }
        }.panel()
    }

    func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading) { Text(t).font(.caption2).foregroundStyle(.secondary); Text(v).font(.callout.monospacedDigit()) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
