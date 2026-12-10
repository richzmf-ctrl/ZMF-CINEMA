import Foundation
import CryptoKit
import LocalAuthentication

/// Local Model Manager backend: downloads weights as *data* only (never executable code), verifies integrity,
/// and only marks a model compatible after a real load test.
@MainActor
final class ModelStore: ObservableObject {
    static let shared = ModelStore()
    @Published var activeDownload: UUID?
    @Published var statusText = ""

    var store: AppStore { AppStore.shared }

    nonisolated static func fileSize(_ url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let n = attrs[.size] as? NSNumber else { return 0 }
        return n.int64Value
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 8 * 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func download(entryID: UUID, from urlString: String, expectedSHA: String) async {
        guard var entry = store.db.models.first(where: { $0.id == entryID }) else { return }
        if store.db.settings.offlineMode { statusText = "Offline Production Mode is on — downloads are blocked."; return }
        guard let url = URL(string: urlString), url.scheme == "https" else { statusText = "Enter a valid https:// URL."; return }
        let hw = Hardware.snapshot()
        if hw.storageFree < 2_000_000_000 { statusText = "Less than 2 GB free — free up space before downloading models."; return }
        activeDownload = entryID
        statusText = "Downloading… (only this file is requested; nothing from your library is uploaded)"
        defer { activeDownload = nil }
        do {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("ZMFTube/0.1.1", forHTTPHeaderField: "User-Agent")
            let (tmp, response) = try await URLSession.shared.download(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else {
                store.logNetwork(urlString, purpose: "Model download: \(entry.name)", bytes: 0, ok: false)
                statusText = "Server returned HTTP \(code)."
                return
            }
            let ext = url.pathExtension.isEmpty ? "bin" : url.pathExtension
            let name = "\(entry.id.uuidString).\(ext)"
            let dest = AppPaths.models.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            let size = ModelStore.fileSize(dest)
            store.logNetwork(urlString, purpose: "Model download: \(entry.name)", bytes: size, ok: true)
            statusText = "Verifying integrity…"
            let digest = try await Task.detached { try ModelStore.sha256(of: dest) }.value
            if !expectedSHA.isEmpty && expectedSHA.lowercased() != digest {
                try? FileManager.default.removeItem(at: dest)
                statusText = "SHA-256 mismatch — file deleted."
                return
            }
            entry.localFileName = name
            entry.sizeBytes = size
            entry.sha256 = digest
            entry = await compatibilityCheck(entry)
            store.update(entry)
            statusText = "Downloaded \(size.byteString). \(entry.testNote)"
        } catch {
            store.logNetwork(urlString, purpose: "Model download: \(entry.name)", bytes: 0, ok: false)
            statusText = "Download failed: \(error.localizedDescription)"
        }
    }

    func importFile(entryID: UUID, from src: URL) async {
        guard var entry = store.db.models.first(where: { $0.id == entryID }) else { return }
        statusText = "Importing…"
        do {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            let ext = src.pathExtension.isEmpty ? "bin" : src.pathExtension
            let name = "\(entry.id.uuidString).\(ext)"
            let dest = AppPaths.models.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
            entry.localFileName = name
            entry.sizeBytes = Int64(AppPaths.directorySize(dest))
            if entry.sizeBytes == 0 { entry.sizeBytes = ModelStore.fileSize(dest) }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dest.path, isDirectory: &isDir), !isDir.boolValue {
                entry.sha256 = (try? await Task.detached { try ModelStore.sha256(of: dest) }.value) ?? ""
            }
            entry = await compatibilityCheck(entry)
            store.update(entry)
            statusText = entry.testNote
        } catch {
            statusText = "Import failed: \(error.localizedDescription)"
        }
    }

    /// Never marks a model compatible because a file exists. Core ML files get a real compile+load test.
    func compatibilityCheck(_ e: ModelEntry) async -> ModelEntry {
        var entry = e
        guard let name = entry.localFileName else { return entry }
        let url = AppPaths.models.appendingPathComponent(name)
        let ext = url.pathExtension.lowercased()
        if ext == "mlmodel" || ext == "mlpackage" {
            let r = await Hardware.loadTestCoreML(url)
            entry.status = r.ok ? .implementedNotDeviceTested : .hardwareIncompatible
            entry.testNote = r.ok ? "Core ML load test passed. " + r.report + " No production stage uses this model yet in v0.1.1." : r.report
            entry.benchmark = r.report
        } else if ext == "gguf" {
            entry.status = .missingModel
            entry.testNote = "Weights stored. GGUF needs the llama.cpp runtime, which is not bundled in v0.1.1 — not marked compatible."
        } else if ["safetensors", "pt", "pth", "ckpt", "bin", "onnx"].contains(ext) {
            entry.status = .missingModel
            entry.testNote = "Weights stored. No iOS runtime for .\(ext) is integrated in v0.1.1 — not marked compatible."
        } else {
            entry.status = .missingModel
            entry.testNote = "Stored, but this file type has no runtime in ZMF TUBE v0.1.1."
        }
        return entry
    }

    func remove(_ e: ModelEntry) {
        var entry = e
        if let n = entry.localFileName { try? FileManager.default.removeItem(at: AppPaths.models.appendingPathComponent(n)) }
        entry.localFileName = nil
        entry.sizeBytes = 0
        entry.sha256 = ""
        if !entry.builtIn { entry.status = .missingModel; entry.testNote = "Removed." }
        store.update(entry)
    }
}

enum Security {
    static func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { return true } // no passcode set: nothing to protect with
        do { return try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
        catch { return false }
    }
}
