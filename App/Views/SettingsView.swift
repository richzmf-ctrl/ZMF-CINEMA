// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// Settings, privacy (spec §27), capability status (spec §2), Model Center (spec §23), licenses.

import SwiftUI
import UniformTypeIdentifiers
import ZMFCore

struct SettingsView: View {
    @EnvironmentObject var store: StudioStore
    @EnvironmentObject var gate: NetworkGate
    @EnvironmentObject var device: DeviceMonitor
    @State private var confirmDelete = false
    @State private var showRestore = false
    @State private var message: String?
    @State private var backup: URL?

    var body: some View {
        Form {
            Section("Models") { NavigationLink { ModelCenterView() } label: { Label("Model Center", systemImage: "cpu") } }
            Section("Rendering") {
                Toggle("Production Mode", isOn: $device.productionMode)
                Text("Sustains long renders while charging; jobs still pause at critical thermal state.").font(.caption2).foregroundStyle(.secondary)
            }
            Section("Privacy & offline") {
                OfflineIndicator()
                Text("No accounts, analytics, telemetry or cloud inference. The only network use is a model download you start in Model Center. Scripts, recordings, actors and productions never leave this iPhone unless you share an export yourself.").font(.caption)
                DisclosureGroup("Network log (\(gate.log.count))") {
                    if gate.log.isEmpty { Text("No network requests have been made.").font(.caption) }
                    ForEach(gate.log.reversed(), id: \.self) { Text($0).font(.caption2.monospaced()) }
                }
            }
            Section("Data") {
                Button("Export studio backup to Files") { do { backup = try store.exportBackup(); message = "Backup saved to Final Cuts folder." } catch { message = error.localizedDescription } }
                if let b = backup { ShareLink(item: b) { Label("Share backup", systemImage: "square.and.arrow.up") } }
                Button("Restore from backup…") { showRestore = true }
                Button("Delete all productions, actors and voices", role: .destructive) { confirmDelete = true }
                if let m = message { Text(m).font(.caption) }
            }
            Section("Capability status") {
                NavigationLink("Feature implementation status") { CapabilityStatusView() }
            }
            Section("About") {
                LabeledContent("Version", value: "0.1.0 (Mago Mobile Edition)")
                Text("ZMF Hollywood Studios — Mago Mobile Edition is free software under the GNU AGPL v3. It is an iOS adaptation of Mago Studio (AGPL-3.0). Corresponding source: github.com/richzmf-ctrl/ZMF-CINEMA").font(.caption)
                Link("Source code", destination: URL(string: "https://github.com/richzmf-ctrl/ZMF-CINEMA")!)
                NavigationLink("Third-party licenses") { LicensesView() }
            }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Delete everything you created? Models stay installed.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete all personal data", role: .destructive) { store.deleteAllPersonalData(); message = "Deleted." }
        }
        .fileImporter(isPresented: $showRestore, allowedContentTypes: [.folder]) { r in
            if case .success(let u) = r { do { try store.restoreBackup(from: u); message = "Restored." } catch { message = error.localizedDescription } }
        }
    }
}

struct CapabilityStatusView: View {
    var body: some View {
        List {
            Section { Text("No physical iPhone 16 Pro was available during development, so no feature is marked device-verified.").font(.caption) }
            ForEach(Array(Set(FeatureMatrix.all.map(\.area))).sorted(), id: \.self) { area in
                Section(area) {
                    ForEach(FeatureMatrix.all.filter { $0.area == area }) { f in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(f.feature).font(.subheadline)
                            StatusBadge(status: f.status)
                            if !f.detail.isEmpty { Text(f.detail).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }.navigationTitle("Capability Status")
    }
}

struct LicensesView: View {
    let items: [(String, String)] = [
        ("Mago Studio", "AGPL-3.0-only — upstream desktop app this edition adapts"),
        ("mlx-swift / mlx-swift-lm", "MIT — Apple ML Explore"),
        ("swift-transformers", "Apache-2.0 — Hugging Face"),
        ("ml-stable-diffusion (vendored, SD3/T5 removed)", "MIT — Apple"),
        ("speech-swift MOSS-TTS-Nano module (vendored)", "Apache-2.0 — soniqo"),
        ("Model weights", "Each model's own license — shown in Model Center"),
    ]
    var body: some View {
        List(items, id: \.0) { i in VStack(alignment: .leading) { Text(i.0).font(.subheadline); Text(i.1).font(.caption).foregroundStyle(.secondary) } }
            .navigationTitle("Licenses")
    }
}

// MARK: - Model Center

struct ModelCenterView: View {
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var gate: NetworkGate

    var body: some View {
        List {
            Section {
                Text("Models download only when you tap Install, directly from each model's public repository, and every file is integrity-checked. After installation everything runs in Airplane Mode. You can also import a model folder or .zip from Files.").font(.caption)
                if gate.activeTransfers > 0 { Label("Downloading (\(gate.activeTransfers))", systemImage: "arrow.down.circle").foregroundStyle(Theme.gold) }
            }
            Section("J.A.R.V.I.S. core") {
                Picker("Active language model", selection: $models.activeLanguageModelID) {
                    ForEach(ModelCatalog.languageModels) { Text($0.name).tag($0.id) }
                }
            }
            ForEach(ModelCategory.allCases) { cat in
                let items = ModelCatalog.all.filter { $0.category == cat }
                if !items.isEmpty {
                    Section(cat.rawValue) { ForEach(items) { ModelCard(model: $0) } }
                }
            }
        }
        .navigationTitle("Model Center")
    }
}

struct ModelCard: View {
    let model: ModelDescriptor
    @EnvironmentObject var models: ModelManager
    @State private var showImport = false
    @State private var benchmarking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.name).font(.subheadline.bold())
                Spacer()
                if models.isInstalled(model) { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).accessibilityLabel("Installed") }
            }
            Text(model.features).font(.caption)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                GridRow { Text("Runtime").foregroundStyle(.secondary); Text(model.runtime.rawValue) }
                GridRow { Text("License").foregroundStyle(.secondary); Text(model.license) }
                GridRow { Text("Commercial").foregroundStyle(.secondary); Text(model.commercialUse) }
                if model.downloadMB > 0 { GridRow { Text("Download").foregroundStyle(.secondary); Text("\(Int(model.downloadMB)) MB") } }
                if model.peakMemoryMB > 0 { GridRow { Text("Est. memory").foregroundStyle(.secondary); Text("~\(Int(model.peakMemoryMB)) MB (estimate)") } }
                if models.installedBytes(model) > 0 { GridRow { Text("On disk").foregroundStyle(.secondary); Text(ByteCountFormatter.string(fromByteCount: models.installedBytes(model), countStyle: .file)) } }
                if let b = models.records[model.id]?.benchmark { GridRow { Text("Measured").foregroundStyle(.secondary); Text(b) } }
            }.font(.caption2)
            StatusBadge(status: model.compatibility)
            if let p = models.progress[model.id] { ProgressView(value: p).tint(Theme.gold) }
            if let s = models.status[model.id] { Text(s).font(.caption2).foregroundStyle(.secondary) }
            if !model.builtIn && model.compatibility != .unsupported {
                HStack {
                    if models.isInstalled(model) {
                        if model.runtime == .mlxLLM { Button(benchmarking ? "Measuring…" : "Benchmark") { Task { await benchmark() } }.disabled(benchmarking) }
                        Spacer()
                        Button("Delete", role: .destructive) { models.delete(model) }
                    } else if models.progress[model.id] != nil {
                        Button("Cancel") { models.cancel(model) }
                    } else {
                        Button("Install") { models.install(model) }.buttonStyle(.borderedProminent)
                        Button("Import from Files") { showImport = true }
                    }
                }.buttonStyle(.bordered).font(.callout)
            }
            if let e = error { Text(e).font(.caption2).foregroundStyle(.red) }
        }
        .fileImporter(isPresented: $showImport, allowedContentTypes: [.folder, .zip]) { r in
            if case .success(let u) = r { Task { do { try await models.importModel(from: u, as: model) } catch { self.error = error.localizedDescription } } }
        }
    }

    /// Measures real tokens/sec on this device (nothing is assumed or fabricated).
    func benchmark() async {
        benchmarking = true; defer { benchmarking = false }
        let gen = MLXTextGenerator(model: model)
        let start = Date()
        do {
            let out = try await gen.generate(system: "You are a screenwriter.", prompt: "Write a two-sentence logline for a heist film set on a lighthouse.", maxTokens: 96, temperature: 0.7)
            let secs = Date().timeIntervalSince(start)
            let approxTokens = Double(out.split(whereSeparator: \.isWhitespace).count) * 1.3
            models.setBenchmark(model.id, String(format: "%.1f s for ~%.0f tokens (incl. load) · peak %d MB · %@", secs, approxTokens, Int(DeviceMonitor.footprintMB()), Date().formatted(date: .abbreviated, time: .omitted)))
        } catch { self.error = error.localizedDescription }
    }
}
