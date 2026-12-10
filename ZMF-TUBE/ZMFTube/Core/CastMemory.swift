import Foundation
import Vision
import UIKit
import CoreGraphics

// MARK: - Series cast memory (stored in its own file: castmemory.json)

/// One remembered look of a role, learned from a region of a source keyframe that you tagged or confirmed.
/// Works for any on-screen character, including Minecraft-style game characters: it compares the whole
/// region's appearance (Vision image feature print + colour signature) instead of relying on human-face detection.
struct AppearanceSample: Identifiable, Codable, Hashable {
    var id = UUID()
    var print: [Float]
    var color: [Float]
    var thumbFileName: String?
    var sourceVideoID: UUID?
    var createdAt = Date()
}

struct CastingRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var fromActor: String
    var toActor: String
}

struct CastMemoryEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var productionID: UUID
    var slotID: UUID
    var samples: [AppearanceSample] = []
    var history: [CastingRecord] = []
}

/// A role marked on a manifest shot. `confirmed == false` means it is only a suggestion from cast memory.
struct RoleTag: Identifiable, Codable, Hashable {
    var id = UUID()
    var productionID: UUID
    var slotID: UUID
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var confirmed: Bool
    var score: Double = 1

    var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

struct RegionFeatures {
    var rect: CGRect      // normalized, origin top-left
    var print: [Float]
    var color: [Float]
}

struct RoleSuggestion {
    var slotID: UUID
    var rect: CGRect
    var score: Double
}

// MARK: - Recognizer

enum CastRecognizer {
    static let maxSamplesPerRole = 12
    static let defaultThreshold = 0.8

    static func featurePrint(_ image: CGImage) -> [Float]? {
        let req = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([req]) } catch { return nil }
        guard let obs = req.results?.first, obs.elementType == .float else { return nil }
        let n = obs.elementCount
        let values: [Float] = obs.data.withUnsafeBytes { raw in
            Array(raw.bindMemory(to: Float.self).prefix(n))
        }
        return values.isEmpty ? nil : values
    }

    /// 4×4×4 RGB histogram of the region. Game characters are strongly identified by hair/outfit colours.
    static func colorSignature(_ image: CGImage) -> [Float] {
        let w = 24, h = 24
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        px.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var hist = [Float](repeating: 0, count: 64)
        for i in stride(from: 0, to: px.count, by: 4) {
            let idx = (Int(px[i]) >> 6) * 16 + (Int(px[i + 1]) >> 6) * 4 + (Int(px[i + 2]) >> 6)
            hist[idx] += 1
        }
        let n = Float(w * h)
        return hist.map { $0 / n }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Double {
        let n = min(a.count, b.count)
        if n == 0 { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<n { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        if na <= 0 || nb <= 0 { return 0 }
        return Double(dot / (na.squareRoot() * nb.squareRoot()))
    }

    static func intersection(_ a: [Float], _ b: [Float]) -> Double {
        let n = min(a.count, b.count)
        var s: Float = 0
        for i in 0..<n { s += min(a[i], b[i]) }
        return Double(s)
    }

    /// 0...1 similarity between a region and a remembered sample.
    static func score(print: [Float], color: [Float], sample: AppearanceSample) -> Double {
        0.65 * max(0, cosine(print, sample.print)) + 0.35 * intersection(color, sample.color)
    }

    static func crop(_ image: CGImage, to r: CGRect) -> CGImage? {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let full = CGRect(x: 0, y: 0, width: W, height: H)
        let px = CGRect(x: r.minX * W, y: r.minY * H, width: r.width * W, height: r.height * H).integral.intersection(full)
        if px.isNull || px.width < 8 || px.height < 8 { return nil }
        return image.cropping(to: px)
    }

    private static func clampUnit(_ r: CGRect) -> CGRect {
        r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// Places where a character might be: human faces and bodies when Vision finds them, salient objects,
    /// and a fixed grid of windows so non-human (blocky) characters are always covered.
    static func candidateRects(_ image: CGImage) -> [CGRect] {
        var rects: [CGRect] = []
        func flip(_ b: CGRect) -> CGRect { CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        let faces = VNDetectFaceRectanglesRequest()
        if (try? handler.perform([faces])) != nil {
            for f in faces.results ?? [] {
                let b = flip(f.boundingBox)
                rects.append(b.insetBy(dx: -b.width * 0.3, dy: -b.height * 0.3))
            }
        }
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        if (try? handler.perform([humans])) != nil {
            for h in humans.results ?? [] { rects.append(flip(h.boundingBox)) }
        }
        let saliency = VNGenerateObjectnessBasedSaliencyImageRequest()
        if (try? handler.perform([saliency])) != nil {
            for o in saliency.results?.first?.salientObjects ?? [] { rects.append(flip(o.boundingBox)) }
        }
        let windows: [(CGFloat, CGFloat)] = [(0.34, 0.7), (0.22, 0.5)]
        for (w, h) in windows {
            var x: CGFloat = 0
            while x + w <= 1.0001 {
                rects.append(CGRect(x: x, y: (1 - h) / 2, width: w, height: h))
                rects.append(CGRect(x: x, y: 1 - h, width: w, height: h))
                x += w / 2
            }
        }
        return rects.map { clampUnit($0) }.filter { !$0.isNull && $0.width > 0.04 && $0.height > 0.04 }
    }

    static func regionFeatures(_ image: CGImage) -> [RegionFeatures] {
        var out: [RegionFeatures] = []
        for r in candidateRects(image) {
            guard let c = crop(image, to: r), let fp = featurePrint(c) else { continue }
            out.append(RegionFeatures(rect: r, print: fp, color: colorSignature(c)))
        }
        return out
    }

    /// Best remembered role per region, strongest first. Each region is given to at most one role.
    static func suggest(regions: [RegionFeatures], memory: [CastMemoryEntry], threshold: Double) -> [RoleSuggestion] {
        var candidates: [(slot: UUID, region: Int, score: Double)] = []
        for m in memory where !m.samples.isEmpty {
            var bestRegion = -1
            var bestScore = 0.0
            for (ri, r) in regions.enumerated() {
                for s in m.samples {
                    let sc = score(print: r.print, color: r.color, sample: s)
                    if sc > bestScore { bestScore = sc; bestRegion = ri }
                }
            }
            if bestRegion >= 0 && bestScore >= threshold { candidates.append((m.slotID, bestRegion, bestScore)) }
        }
        candidates.sort { $0.score > $1.score }
        var used = Set<Int>()
        var out: [RoleSuggestion] = []
        for c in candidates where !used.contains(c.region) {
            used.insert(c.region)
            out.append(RoleSuggestion(slotID: c.slot, rect: regions[c.region].rect, score: c.score))
        }
        return Array(out.prefix(5))
    }
}

// MARK: - Store helpers

extension AppStore {
    func memoryEntry(_ productionID: UUID, _ slotID: UUID) -> CastMemoryEntry? {
        castMemory.first { $0.productionID == productionID && $0.slotID == slotID }
    }

    private func memoryIndex(_ productionID: UUID, _ slotID: UUID) -> Int {
        if let i = castMemory.firstIndex(where: { $0.productionID == productionID && $0.slotID == slotID }) { return i }
        castMemory.append(CastMemoryEntry(productionID: productionID, slotID: slotID))
        return castMemory.count - 1
    }

    func learn(productionID: UUID, slotID: UUID, sample: AppearanceSample) {
        let i = memoryIndex(productionID, slotID)
        var e = castMemory[i]
        e.samples.append(sample)
        while e.samples.count > CastRecognizer.maxSamplesPerRole {
            let old = e.samples.removeFirst()
            if let u = AppPaths.thumb(old.thumbFileName) { try? FileManager.default.removeItem(at: u) }
        }
        castMemory[i] = e
    }

    func forgetSamples(productionID: UUID, slotID: UUID) {
        guard let i = castMemory.firstIndex(where: { $0.productionID == productionID && $0.slotID == slotID }) else { return }
        for s in castMemory[i].samples { if let u = AppPaths.thumb(s.thumbFileName) { try? FileManager.default.removeItem(at: u) } }
        castMemory[i].samples = []
    }

    /// Records who played who whenever a role's actor changes.
    func recordCastChanges(old: Production, new: Production) {
        for slot in new.castSlots {
            let before = old.castSlots.first { $0.id == slot.id }?.actorID
            if before == slot.actorID { continue }
            let i = memoryIndex(new.id, slot.id)
            castMemory[i].history.append(CastingRecord(fromActor: actor(before)?.fullName ?? "Uncast",
                                                       toActor: actor(slot.actorID)?.fullName ?? "Uncast"))
        }
    }

    /// The actor who plays a character in this series. The series cast list wins over the character's default actor.
    func castActor(forCharacter id: UUID?, in p: Production?) -> DigitalActor? {
        guard let id else { return nil }
        if let slot = p?.castSlots.first(where: { $0.characterID == id }), let a = actor(slot.actorID) { return a }
        return actor(character(id)?.actorID)
    }

    /// Makes sure a role has a character record so shots and dialogue can point at it.
    @discardableResult
    func ensureCharacter(productionID: UUID, slotID: UUID) -> UUID? {
        guard var p = production(productionID), let i = p.castSlots.firstIndex(where: { $0.id == slotID }) else { return nil }
        if let c = p.castSlots[i].characterID, character(c) != nil { return c }
        var c = FictionalCharacter(name: p.castSlots[i].roleName)
        c.source = p.kind == .myStreet ? .myStreetSlot : .originalUniverse
        c.actorID = p.castSlots[i].actorID
        characters.append(c)
        p.castSlots[i].characterID = c.id
        update(p)
        return c.id
    }

    func mutateManifestShot(_ manifestID: UUID, _ shotID: UUID, _ f: (inout ManifestShot) -> Void) {
        guard let mi = db.manifests.firstIndex(where: { $0.id == manifestID }),
              let si = db.manifests[mi].shots.firstIndex(where: { $0.id == shotID }) else { return }
        var m = db.manifests[mi]
        f(&m.shots[si])
        db.manifests[mi] = m
    }

    /// Replaces unconfirmed suggestions on many shots in one save. Confirmed tags are never touched.
    func applySuggestions(_ manifestID: UUID, productionID: UUID, _ batch: [(shotID: UUID, found: [RoleSuggestion])]) {
        guard let mi = db.manifests.firstIndex(where: { $0.id == manifestID }) else { return }
        var m = db.manifests[mi]
        for item in batch {
            guard let si = m.shots.firstIndex(where: { $0.id == item.shotID }) else { continue }
            var tags = (m.shots[si].roleTags ?? []).filter { $0.confirmed }
            for s in item.found where !tags.contains(where: { $0.slotID == s.slotID }) {
                tags.append(RoleTag(productionID: productionID, slotID: s.slotID, x: Double(s.rect.minX), y: Double(s.rect.minY),
                                    w: Double(s.rect.width), h: Double(s.rect.height), confirmed: false, score: s.score))
            }
            m.shots[si].roleTags = tags
        }
        db.manifests[mi] = m
    }
}
