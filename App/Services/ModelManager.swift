// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Local Model Center (spec §23). Models are fetched only when the user taps Install, from
// the model's original public Hugging Face repository, with SHA-256 verification of every
// LFS file (and git-blob SHA-1 for small files). Installed models are plain weight files in
// the sandbox; no code is ever downloaded or executed. Users can also import a model folder
// or .zip from Files. After installation inference runs fully offline.

import CryptoKit
import Foundation
import ZMFCore

enum ModelCategory: String, CaseIterable, Codable, Identifiable {
    case screenwriting = "Screenwriting", imageGeneration = "Image generation", imageUnderstanding = "Image understanding",
         voiceCloning = "Voice cloning", speechSynthesis = "Speech synthesis", speechRecognition = "Speech recognition",
         lipSync = "Lip synchronization", imageAnimation = "Image animation", videoGeneration = "Video generation",
         segmentation = "Segmentation", upscaling = "Upscaling", musicGeneration = "Music generation"
    var id: String { rawValue }
}

enum ModelRuntime: String, Codable { case mlxLLM = "MLX Swift LM", coreMLDiffusion = "Core ML (ml-stable-diffusion)", coreMLMoss = "Core ML (MOSS-TTS-Nano)", system = "Built into iOS", none = "—" }

struct ModelDescriptor: Identifiable, Hashable, Codable {
    var id: String                 // Hugging Face repo id or system id
    var name: String
    var version: String
    var category: ModelCategory
    var runtime: ModelRuntime
    var license: String
    var commercialUse: String
    var source: String
    var downloadMB: Double
    var peakMemoryMB: Double
    var compatibility: ImplementationStatus
    var features: String
    var include: [String] = []     // path globs to download; empty = everything
    var archiveSuffix: String? = nil   // e.g. "split_einsum_v2_compiled.zip" → download + extract
    var builtIn: Bool { runtime == .system || runtime == .none }
}

enum ModelCatalog {
    static let all: [ModelDescriptor] = [
        ModelDescriptor(id: "mlx-community/Qwen3-1.7B-4bit", name: "Qwen3 1.7B (4-bit)", version: "Qwen3 · MLX 4-bit", category: .screenwriting, runtime: .mlxLLM,
                        license: "Apache-2.0", commercialUse: "Permitted (Apache-2.0)", source: "https://huggingface.co/mlx-community/Qwen3-1.7B-4bit",
                        downloadMB: 980, peakMemoryMB: 1700, compatibility: .needsDeviceVerification,
                        features: "Recommended J.A.R.V.I.S. core: screenplays, adaptation, departments.", include: ["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"]),
        ModelDescriptor(id: "mlx-community/Qwen3-0.6B-4bit", name: "Qwen3 0.6B (4-bit)", version: "Qwen3 · MLX 4-bit", category: .screenwriting, runtime: .mlxLLM,
                        license: "Apache-2.0", commercialUse: "Permitted (Apache-2.0)", source: "https://huggingface.co/mlx-community/Qwen3-0.6B-4bit",
                        downloadMB: 340, peakMemoryMB: 800, compatibility: .needsDeviceVerification,
                        features: "Fast, low-memory drafts. Lower writing quality.", include: ["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"]),
        ModelDescriptor(id: "mlx-community/Llama-3.2-3B-Instruct-4bit", name: "Llama 3.2 3B Instruct (4-bit)", version: "Llama 3.2 · MLX 4-bit", category: .screenwriting, runtime: .mlxLLM,
                        license: "Llama 3.2 Community License", commercialUse: "Permitted with Llama 3.2 license terms (attribution, AUP; >700M MAU needs a license)",
                        source: "https://huggingface.co/mlx-community/Llama-3.2-3B-Instruct-4bit",
                        downloadMB: 1800, peakMemoryMB: 2800, compatibility: .experimental,
                        features: "Higher-quality prose; needs the increased-memory-limit entitlement.", include: ["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"]),
        ModelDescriptor(id: "mlx-community/Llama-3.2-1B-Instruct-4bit", name: "Llama 3.2 1B Instruct (4-bit)", version: "Llama 3.2 · MLX 4-bit", category: .screenwriting, runtime: .mlxLLM,
                        license: "Llama 3.2 Community License", commercialUse: "Permitted with Llama 3.2 license terms",
                        source: "https://huggingface.co/mlx-community/Llama-3.2-1B-Instruct-4bit",
                        downloadMB: 700, peakMemoryMB: 1200, compatibility: .needsDeviceVerification,
                        features: "Small general model.", include: ["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"]),
        ModelDescriptor(id: "mlx-community/gemma-3-1b-it-qat-4bit", name: "Gemma 3 1B IT QAT (4-bit)", version: "Gemma 3 · MLX 4-bit", category: .screenwriting, runtime: .mlxLLM,
                        license: "Gemma Terms of Use", commercialUse: "Permitted under Gemma Terms (use restrictions apply)",
                        source: "https://huggingface.co/mlx-community/gemma-3-1b-it-qat-4bit",
                        downloadMB: 730, peakMemoryMB: 1200, compatibility: .needsDeviceVerification,
                        features: "Small general model.", include: ["*.json", "*.safetensors", "*.txt", "*.model", "*.jinja"]),
        ModelDescriptor(id: "apple/coreml-stable-diffusion-2-1-base-palettized", name: "Stable Diffusion 2.1 base (Core ML, 6-bit palettized)", version: "SD 2.1 base · split-einsum v2",
                        category: .imageGeneration, runtime: .coreMLDiffusion, license: "CreativeML Open RAIL++-M",
                        commercialUse: "Permitted subject to RAIL++-M use-based restrictions", source: "https://huggingface.co/apple/coreml-stable-diffusion-2-1-base-palettized",
                        downloadMB: 1300, peakMemoryMB: 1500, compatibility: .needsDeviceVerification,
                        features: "Storyboards, character references, locations, props at 512×512 on the Neural Engine.",
                        archiveSuffix: "split_einsum_v2_compiled.zip"),
        ModelDescriptor(id: "aufklarer/MOSS-TTS-Nano-100M-CoreML", name: "MOSS-TTS-Nano 100M (Core ML)", version: "MOSS-TTS-Nano-100M + Audio-Tokenizer-Nano",
                        category: .voiceCloning, runtime: .coreMLMoss, license: "Apache-2.0", commercialUse: "Permitted (Apache-2.0); requires speaker authorization",
                        source: "https://huggingface.co/aufklarer/MOSS-TTS-Nano-100M-CoreML", downloadMB: 370, peakMemoryMB: 900,
                        compatibility: .experimental, features: "Zero-shot reference-conditioned voice cloning, no transcript required, 48 kHz.",
                        include: ["config.json", "tokenizer_swift.json", "GlobalDecoder.mlmodelc/*", "LocalDecoder.mlmodelc/*", "CodecDecoder.mlmodelc/*", "CodecEncoder.mlmodelc/*"]),
        ModelDescriptor(id: "system.avspeech", name: "iOS system speech (AVSpeechSynthesizer)", version: "iOS 18", category: .speechSynthesis, runtime: .system,
                        license: "Apple iOS", commercialUse: "Use within iOS terms", source: "Built into iOS", downloadMB: 0, peakMemoryMB: 50,
                        compatibility: .needsDeviceVerification, features: "Standard TTS — NOT voice cloning. Labelled wherever used."),
        ModelDescriptor(id: "system.speech-recognition", name: "On-device speech recognition (SFSpeechRecognizer)", version: "iOS 18", category: .speechRecognition, runtime: .system,
                        license: "Apple iOS", commercialUse: "Use within iOS terms", source: "Built into iOS", downloadMB: 0, peakMemoryMB: 80,
                        compatibility: .needsDeviceVerification, features: "Transcribe imported footage with requiresOnDeviceRecognition = true."),
        ModelDescriptor(id: "system.vision-segmentation", name: "Vision person segmentation", version: "iOS 18", category: .segmentation, runtime: .system,
                        license: "Apple iOS", commercialUse: "Use within iOS terms", source: "Built into iOS", downloadMB: 0, peakMemoryMB: 120,
                        compatibility: .needsDeviceVerification, features: "Masks, background replacement, green-screen-free compositing."),
        ModelDescriptor(id: "system.vision-face", name: "Vision face landmarks", version: "iOS 18", category: .imageUnderstanding, runtime: .system,
                        license: "Apple iOS", commercialUse: "Use within iOS terms", source: "Built into iOS", downloadMB: 0, peakMemoryMB: 60,
                        compatibility: .needsDeviceVerification, features: "Face/mouth/eye location for procedural lip-sync and blinking."),
        ModelDescriptor(id: "procedural.lipsync", name: "Procedural viseme lip-sync", version: "ZMF 0.1", category: .lipSync, runtime: .system,
                        license: "AGPL-3.0 (ZMF code)", commercialUse: "Yes", source: "This app", downloadMB: 0, peakMemoryMB: 30,
                        compatibility: .experimental, features: "Text + audio-envelope visemes. Not neural lip-sync."),
        ModelDescriptor(id: "procedural.motion", name: "Procedural image animation", version: "ZMF 0.1", category: .imageAnimation, runtime: .system,
                        license: "AGPL-3.0 (ZMF code)", commercialUse: "Yes", source: "This app", downloadMB: 0, peakMemoryMB: 200,
                        compatibility: .needsDeviceVerification, features: "Dolly/pan/crane/handheld camera moves on stills. Not generative video."),
        ModelDescriptor(id: "coreimage.lanczos", name: "Lanczos upscaler (Core Image)", version: "iOS 18", category: .upscaling, runtime: .system,
                        license: "Apple iOS", commercialUse: "Use within iOS terms", source: "Built into iOS", downloadMB: 0, peakMemoryMB: 150,
                        compatibility: .needsDeviceVerification, features: "Non-AI resampling for export. Never labelled as native AI resolution."),
        ModelDescriptor(id: "procedural.score", name: "Procedural score synthesizer", version: "ZMF 0.1", category: .musicGeneration, runtime: .system,
                        license: "AGPL-3.0 (ZMF code)", commercialUse: "Yes — original output", source: "This app", downloadMB: 0, peakMemoryMB: 40,
                        compatibility: .needsDeviceVerification, features: "8 mood styles. Neural music generation not integrated."),
        ModelDescriptor(id: "research.video", name: "Local text/image-to-video (research)", version: "—", category: .videoGeneration, runtime: .none,
                        license: "—", commercialUse: "—", source: "docs/VIDEO_MODEL_RESEARCH.md", downloadMB: 0, peakMemoryMB: 0,
                        compatibility: .unsupported, features: "No candidate verified to fit iPhone memory/thermal limits. Backend D is disabled."),
    ]
    static func model(_ id: String) -> ModelDescriptor? { all.first { $0.id == id } }
    static var languageModels: [ModelDescriptor] { all.filter { $0.runtime == .mlxLLM } }
}

enum ModelError: LocalizedError {
    case networkNotApproved, listing(String), integrity(String), noMatchingFiles, http(Int, String)
    var errorDescription: String? {
        switch self {
        case .networkNotApproved: "Network access is only allowed for downloads you approve."
        case .listing(let s): "Could not list model files: \(s)"
        case .integrity(let f): "Integrity check failed for \(f). The file was deleted."
        case .noMatchingFiles: "The repository has no files matching this model package."
        case .http(let c, let f): "Download failed (HTTP \(c)) for \(f)."
        }
    }
}

/// Network gate (spec §27): the ONLY URLSession in the app lives here and is used only for
/// user-approved model installs. Everything else is offline by construction.
@MainActor
final class NetworkGate: ObservableObject {
    static let shared = NetworkGate()
    @Published private(set) var activeTransfers = 0
    @Published private(set) var log: [String] = []
    var isOffline: Bool { activeTransfers == 0 }
    func begin(_ what: String) { activeTransfers += 1; log.append("\(Date().formatted(date: .omitted, time: .standard)) ↓ \(what)") }
    func end() { activeTransfers = max(0, activeTransfers - 1) }
}

struct InstallRecord: Codable { var id: String; var installedAt: Date; var bytes: Int64; var files: Int; var verifiedFiles: Int; var benchmark: String? }

@MainActor
final class ModelManager: ObservableObject {
    static let shared = ModelManager()
    @Published var records: [String: InstallRecord] = [:]
    @Published var progress: [String: Double] = [:]
    @Published var status: [String: String] = [:]
    @Published var activeLanguageModelID: String = UserDefaults.standard.string(forKey: "activeLLM") ?? "mlx-community/Qwen3-1.7B-4bit" {
        didSet { UserDefaults.standard.set(activeLanguageModelID, forKey: "activeLLM") }
    }
    private var tasks: [String: Task<Void, Never>] = [:]

    nonisolated static var root: URL { AppPaths.models }
    nonisolated static func installDirectory(for m: ModelDescriptor) -> URL { root.appendingPathComponent(m.id.replacingOccurrences(of: "/", with: "__"), isDirectory: true) }
    private var recordsURL: URL { ModelManager.root.appendingPathComponent("installed.json") }

    init() {
        if let d = try? Data(contentsOf: recordsURL), let r = try? JSONDecoder().decode([String: InstallRecord].self, from: d) { records = r }
    }

    func isInstalled(_ m: ModelDescriptor) -> Bool { m.builtIn || records[m.id] != nil }
    var activeLanguageModel: ModelDescriptor? {
        let m = ModelCatalog.model(activeLanguageModelID)
        if let m, isInstalled(m) { return m }
        return ModelCatalog.languageModels.first { isInstalled($0) }
    }
    var imageModel: ModelDescriptor? { ModelCatalog.all.first { $0.runtime == .coreMLDiffusion && isInstalled($0) } }
    var voiceModel: ModelDescriptor? { ModelCatalog.all.first { $0.runtime == .coreMLMoss && isInstalled($0) } }

    func installedBytes(_ m: ModelDescriptor) -> Int64 { records[m.id]?.bytes ?? 0 }

    private func save() { try? JSONEncoder().encode(records).write(to: recordsURL, options: .atomic) }

    func setBenchmark(_ id: String, _ text: String) { records[id]?.benchmark = text; save() }

    func cancel(_ m: ModelDescriptor) { tasks[m.id]?.cancel(); tasks[m.id] = nil; status[m.id] = "Cancelled"; progress[m.id] = nil }

    func delete(_ m: ModelDescriptor) {
        try? FileManager.default.removeItem(at: ModelManager.installDirectory(for: m))
        records[m.id] = nil; save()
        Task { await LLMService.shared.unload() }
    }

    /// User-approved install from the model's public repository.
    func install(_ m: ModelDescriptor) {
        guard !m.builtIn, tasks[m.id] == nil else { return }
        tasks[m.id] = Task { [weak self] in
            guard let self else { return }
            NetworkGate.shared.begin(m.id)
            defer { NetworkGate.shared.end(); self.tasks[m.id] = nil }
            do {
                try await self.performInstall(m)
                self.status[m.id] = "Installed · verified"
            } catch {
                self.status[m.id] = error.localizedDescription
            }
            self.progress[m.id] = nil
        }
    }

    struct HFEntry: Decodable { var type: String; var path: String; var size: Int64?; var oid: String?; var lfs: LFS?; struct LFS: Decodable { var oid: String; var size: Int64 } }

    nonisolated static func glob(_ pattern: String, _ path: String) -> Bool {
        if pattern.hasSuffix("/*") { return path.hasPrefix(String(pattern.dropLast())) }
        if pattern.hasPrefix("*") { return path.hasSuffix(String(pattern.dropFirst())) && !path.contains("/") }
        return path == pattern
    }

    private func performInstall(_ m: ModelDescriptor) async throws {
        let session = URLSession(configuration: .ephemeral)
        status[m.id] = "Listing files…"
        let listURL = URL(string: "https://huggingface.co/api/models/\(m.id)/tree/main?recursive=true")!
        let (data, resp) = try await session.data(from: listURL)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ModelError.listing("HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)") }
        let entries = try JSONDecoder().decode([HFEntry].self, from: data).filter { $0.type == "file" }
        var files: [HFEntry]
        if let suffix = m.archiveSuffix {
            files = entries.filter { $0.path.hasSuffix(suffix) }.prefix(1).map { $0 }
            if files.isEmpty { files = entries.filter { $0.path.contains("split_einsum") && $0.path.hasSuffix("compiled.zip") }.prefix(1).map { $0 } }
        } else {
            files = m.include.isEmpty ? entries : entries.filter { e in m.include.contains { ModelManager.glob($0, e.path) } }
        }
        guard !files.isEmpty else { throw ModelError.noMatchingFiles }
        let dir = ModelManager.installDirectory(for: m)
        let staging = AppPaths.temp.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let total = max(1, files.reduce(Int64(0)) { $0 + ($1.lfs?.size ?? $1.size ?? 0) })
        var done: Int64 = 0
        var verified = 0
        for f in files {
            try Task.checkCancellation()
            status[m.id] = "Downloading \(f.path)"
            let enc = f.path.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            let url = URL(string: "https://huggingface.co/\(m.id)/resolve/main/\(enc)")!
            let (tmp, r) = try await session.download(from: url)
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw ModelError.http((r as? HTTPURLResponse)?.statusCode ?? 0, f.path) }
            // Integrity verification.
            if let lfs = f.lfs {
                let digest = try await Self.sha256(of: tmp)
                guard digest == lfs.oid.lowercased() else { try? FileManager.default.removeItem(at: tmp); throw ModelError.integrity(f.path) }
                verified += 1
            } else if let oid = f.oid {
                let d = try Data(contentsOf: tmp)
                var h = Insecure.SHA1()
                h.update(data: Data("blob \(d.count)\0".utf8)); h.update(data: d)
                guard h.finalize().map({ String(format: "%02x", $0) }).joined() == oid.lowercased() else { throw ModelError.integrity(f.path) }
                verified += 1
            }
            let dest = staging.appendingPathComponent(f.path)
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: tmp, to: dest)
            done += f.lfs?.size ?? f.size ?? 0
            progress[m.id] = Double(done) / Double(total)
        }
        // Archives (Core ML compiled resources) are extracted with the built-in ZIP reader.
        if m.archiveSuffix != nil, let zipFile = files.first {
            status[m.id] = "Extracting…"
            let zipURL = staging.appendingPathComponent(zipFile.path)
            let out = staging.appendingPathComponent("extracted", isDirectory: true)
            try await Task.detached { try ZipArchive(url: zipURL).extractAll(to: out) }.value
            try FileManager.default.removeItem(at: zipURL)
            // Find the folder that contains TextEncoder.mlmodelc / Unet*.mlmodelc
            let resources = Self.findDiffusionRoot(out) ?? out
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: resources, to: dir)
        } else {
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staging, to: dir)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        }
        AppPaths.excludeFromBackup(dir)
        records[m.id] = InstallRecord(id: m.id, installedAt: Date(), bytes: AppPaths.size(of: dir), files: files.count, verifiedFiles: verified, benchmark: records[m.id]?.benchmark)
        save()
    }

    nonisolated static func findDiffusionRoot(_ url: URL) -> URL? {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return nil }
        for case let f as URL in e where f.lastPathComponent == "TextEncoder.mlmodelc" { return f.deletingLastPathComponent() }
        return nil
    }

    nonisolated static func sha256(of url: URL) async throws -> String {
        try await Task.detached {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            var hasher = SHA256()
            while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
            return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Manual import of a model folder or .zip from Files (offline install).
    func importModel(from url: URL, as m: ModelDescriptor) async throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dir = ModelManager.installDirectory(for: m)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        if url.pathExtension.lowercased() == "zip" {
            let tmp = AppPaths.temp.appendingPathComponent(UUID().uuidString)
            try await Task.detached { try ZipArchive(url: url).extractAll(to: tmp) }.value
            let root = m.runtime == .coreMLDiffusion ? (Self.findDiffusionRoot(tmp) ?? tmp) : tmp
            try FileManager.default.moveItem(at: root, to: dir)
        } else {
            try FileManager.default.copyItem(at: url, to: dir)
        }
        // Validate expected structure — weights only, never executable code.
        let fm = FileManager.default
        let ok: Bool
        switch m.runtime {
        case .mlxLLM: ok = fm.fileExists(atPath: dir.appendingPathComponent("config.json").path)
        case .coreMLDiffusion: ok = fm.fileExists(atPath: dir.appendingPathComponent("TextEncoder.mlmodelc").path)
        case .coreMLMoss: ok = fm.fileExists(atPath: dir.appendingPathComponent("tokenizer_swift.json").path)
        default: ok = false
        }
        guard ok else { try? fm.removeItem(at: dir); throw ModelError.noMatchingFiles }
        AppPaths.excludeFromBackup(dir)
        records[m.id] = InstallRecord(id: m.id, installedAt: Date(), bytes: AppPaths.size(of: dir), files: 0, verifiedFiles: 0, benchmark: nil)
        save()
    }
}

/// Sequential model residency (spec §22): language, image and voice models never stay loaded
/// together. Acquiring one family unloads the others first.
actor ResourceCoordinator {
    static let shared = ResourceCoordinator()
    enum Family { case language, image, voice }
    private var current: Family?
    func acquire(_ f: Family) async throws {
        guard current != f else { return }
        if current == .language { await LLMService.shared.unload() }
        if current == .image { await ImageGenService.shared.unload() }
        if current == .voice { await VoiceEngine.shared.unload() }
        current = f
    }
    func releaseAll() async {
        await LLMService.shared.unload(); await ImageGenService.shared.unload(); await VoiceEngine.shared.unload(); current = nil
    }
}
