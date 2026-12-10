import Foundation
import AVFoundation
import Photos

/// A clip on the edit timeline (non-destructive: references source media + in/out points).
struct TimelineClip: Identifiable, Hashable {
    var id = UUID()
    var url: URL
    var trimStart: Double = 0
    var trimEnd: Double = 0           // 0 = until end
    var keepSourceAudio = true
    var dialogue: [(url: URL, offset: Double)] = []
    var label: String = ""

    static func == (l: TimelineClip, r: TimelineClip) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum AssemblyError: LocalizedError {
    case nothingToAssemble, noVideoTrack(String), exportFailed(String)
    var errorDescription: String? {
        switch self {
        case .nothingToAssemble: return "No shots have footage yet. Film, import or generate footage for at least one shot."
        case .noVideoTrack(let s): return "Clip has no decodable video track: \(s)"
        case .exportFailed(let s): return "Export failed: \(s)"
        }
    }
}

/// ZMF CINECORE Mobile — AVFoundation assembly + MP4 export.
enum Assembler {
    static func assemble(clips: [TimelineClip], music: URL?, musicVolume: Float = 0.25, aspect: AspectChoice,
                         outputName: String) async throws -> URL {
        guard !clips.isEmpty else { throw AssemblyError.nothingToAssemble }
        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let srcAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let dlgAudio = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw AssemblyError.exportFailed("Could not create composition tracks") }

        let render = aspect.renderSize
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        var cursor = CMTime.zero
        var audioMixParams: [AVMutableAudioMixInputParameters] = []

        for clip in clips {
            let asset = AVURLAsset(url: clip.url)
            let dur = try await asset.load(.duration)
            guard let sv = try await asset.loadTracks(withMediaType: .video).first else { throw AssemblyError.noVideoTrack(clip.url.lastPathComponent) }
            let start = CMTime(seconds: max(0, clip.trimStart), preferredTimescale: 600)
            var end = clip.trimEnd > 0 ? CMTime(seconds: clip.trimEnd, preferredTimescale: 600) : dur
            if CMTimeCompare(end, dur) > 0 { end = dur }
            guard CMTimeCompare(end, start) > 0 else { continue }
            let range = CMTimeRange(start: start, end: end)
            try vTrack.insertTimeRange(range, of: sv, at: cursor)
            if clip.keepSourceAudio, let sa = try await asset.loadTracks(withMediaType: .audio).first {
                try? srcAudio.insertTimeRange(range, of: sa, at: cursor)
            }
            // Aspect-fit transform for this segment.
            let (natural, pref) = try await sv.load(.naturalSize, .preferredTransform)
            let rect = CGRect(origin: .zero, size: natural).applying(pref)
            let w = abs(rect.width), h = abs(rect.height)
            let scale = min(render.width / max(w, 1), render.height / max(h, 1))
            var t = pref
            t = t.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale))
            t = t.concatenating(CGAffineTransform(translationX: (render.width - w * scale) / 2, y: (render.height - h * scale) / 2))
            layer.setTransform(t, at: cursor)

            for d in clip.dialogue {
                let da = AVURLAsset(url: d.url)
                if let at = try await da.loadTracks(withMediaType: .audio).first {
                    let ddur = try await da.load(.duration)
                    let at0 = CMTimeAdd(cursor, CMTime(seconds: d.offset, preferredTimescale: 600))
                    try? dlgAudio.insertTimeRange(CMTimeRange(start: .zero, duration: ddur), of: at, at: at0)
                }
            }
            cursor = CMTimeAdd(cursor, CMTimeSubtract(end, start))
        }
        guard CMTimeCompare(cursor, .zero) > 0 else { throw AssemblyError.nothingToAssemble }

        // Authorized music bed, looped to the programme length.
        var musicTrack: AVMutableCompositionTrack? = nil
        if let music {
            let ma = AVURLAsset(url: music)
            if let mt = try await ma.loadTracks(withMediaType: .audio).first,
               let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                let mdur = try await ma.load(.duration)
                var at = CMTime.zero
                while CMTimeCompare(at, cursor) < 0 {
                    let len = CMTimeMinimum(mdur, CMTimeSubtract(cursor, at))
                    if CMTimeCompare(len, .zero) <= 0 { break }
                    try? track.insertTimeRange(CMTimeRange(start: .zero, duration: len), of: mt, at: at)
                    at = CMTimeAdd(at, len)
                }
                musicTrack = track
            }
        }
        // Remove empty tracks (they can make export fail), then duck source audio under dialogue.
        for t in comp.tracks where t.segments.isEmpty { comp.removeTrack(t) }
        if !srcAudio.segments.isEmpty {
            let p = AVMutableAudioMixInputParameters(track: srcAudio); p.setVolume(dlgAudio.segments.isEmpty ? 1.0 : 0.6, at: .zero)
            audioMixParams.append(p)
        }
        if !dlgAudio.segments.isEmpty {
            let p = AVMutableAudioMixInputParameters(track: dlgAudio); p.setVolume(1.0, at: .zero)
            audioMixParams.append(p)
        }
        if let mt = musicTrack, !mt.segments.isEmpty {
            let p = AVMutableAudioMixInputParameters(track: mt); p.setVolume(musicVolume, at: .zero)
            audioMixParams.append(p)
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
        instruction.layerInstructions = [layer]
        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = [instruction]

        let mix = AVMutableAudioMix()
        mix.inputParameters = audioMixParams

        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else {
            throw AssemblyError.exportFailed("Export session unavailable")
        }
        export.videoComposition = vc
        export.audioMix = mix
        let out = AppPaths.exports.appendingPathComponent(outputName + ".mp4")
        try? FileManager.default.removeItem(at: out)
        do {
            try await export.export(to: out, as: .mp4)
        } catch {
            throw AssemblyError.exportFailed(error.localizedDescription)
        }
        return out
    }

    /// SubRip subtitles from dialogue timings.
    static func writeSRT(_ cues: [(start: Double, end: Double, text: String)], name: String) -> URL? {
        func ts(_ s: Double) -> String {
            let ms = Int((s * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
        }
        var out = ""
        for (i, c) in cues.enumerated() { out += "\(i + 1)\n\(ts(c.start)) --> \(ts(c.end))\n\(c.text)\n\n" }
        let url = AppPaths.exports.appendingPathComponent(name + ".srt")
        do { try out.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    static func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return true
        } catch { return false }
    }
}
