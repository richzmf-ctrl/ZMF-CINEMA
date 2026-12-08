// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Post-production (spec §19): builds the editing timeline from approved shots, then renders
// it with AVFoundation — A/B video tracks for dissolves, speed changes, crop, opacity and
// volume keyframes, titles and subtitles (Core Animation), multitrack audio mix — and exports
// with a capability check for the requested codec/resolution/frame rate/container.

import AVFoundation
import QuartzCore
import UIKit
import ZMFCore

enum AssemblyError: LocalizedError {
    case emptyTimeline, incompatible(String), export(String)
    var errorDescription: String? {
        switch self {
        case .emptyTimeline: "The timeline has no video clips. Render and approve shots first."
        case .incompatible(let s): "This device cannot export that combination: \(s)"
        case .export(let s): "Export failed: \(s)"
        }
    }
}

enum Assembler {
    /// Auto-assemble: approved (or pinned) shot clips → scenes → production, with dialogue,
    /// score and subtitle tracks. Approved shots only when `approvedOnly`.
    static func buildTimeline(for p: Production, approvedOnly: Bool, scoreFile: String?, ambienceFile: String?) -> Timeline {
        var t = Timeline()
        var lastScene = -1
        for shot in p.shots.sorted(by: { ($0.sceneNumber, $0.index) < ($1.sceneNumber, $1.index) }) {
            if approvedOnly && shot.approval != .approved && !shot.locked { continue }
            guard let v = shot.pinnedVersion, let clipFile = v.clipFile else { continue }
            var c = Clip(assetFile: clipFile, start: 0, duration: shot.duration)
            c.shotID = shot.id
            c.transition = shot.sceneNumber != lastScene && lastScene != -1 ? .fadeBlack : .cut
            lastScene = shot.sceneNumber
            let start = t.track(.video)?.clips.map(\.end).max() ?? 0
            t.append(c, to: .video)
            if let a = v.audioFile {
                var d = Clip(assetFile: a, start: start, duration: shot.duration)
                d.shotID = shot.id
                t.mutateTrack(.dialogue) { $0.clips.append(d) }
            }
            var cursor = start + 0.15
            for line in shot.dialogue {
                var s = Clip(assetFile: "", start: cursor, duration: max(1.2, line.durationSeconds ?? Double(line.text.split(separator: " ").count) / 2.5))
                s.text = "\(line.character.capitalized): \(line.text)"
                t.mutateTrack(.subtitles) { $0.clips.append(s) }
                cursor += s.duration
            }
        }
        let total = t.duration
        if let s = scoreFile, total > 0 {
            var c = Clip(assetFile: s, start: 0, duration: total); c.volume = 0.35
            c.volumeKeys = [Keyframe(time: 0, value: 0), Keyframe(time: 2, value: 0.35), Keyframe(time: max(2.1, total - 3), value: 0.35), Keyframe(time: total, value: 0)]
            t.mutateTrack(.music) { $0.clips = [c] }
        }
        if let a = ambienceFile, total > 0 {
            var c = Clip(assetFile: a, start: 0, duration: total); c.volume = 0.5
            t.mutateTrack(.effects) { $0.clips.append(c) }
        }
        var title = Clip(assetFile: "", start: 0, duration: min(4, max(total, 1))); title.text = p.title
        t.mutateTrack(.titles) { $0.clips = [title] }
        return t
    }

    struct Built { var composition: AVMutableComposition; var video: AVMutableVideoComposition; var audioMix: AVMutableAudioMix }

    static func build(_ t: Timeline, base: URL, settings: ExportSettings, grades: [UUID: ColorGrade] = [:]) async throws -> Built {
        let comp = AVMutableComposition()
        guard let videoTrack = t.track(.video), !videoTrack.clips.isEmpty else { throw AssemblyError.emptyTimeline }
        let vA = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let vB = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        let size = settings.renderSize()
        let renderSize = CGSize(width: size.width, height: size.height)
        let fade = CMTime(seconds: 0.5, preferredTimescale: 600)
        var instructions: [AVMutableVideoCompositionInstruction] = []
        var cursor = CMTime.zero
        var placed: [(track: AVMutableCompositionTrack, range: CMTimeRange, clip: Clip, natural: CGSize, transform: CGAffineTransform)] = []

        for (i, clip) in videoTrack.clips.enumerated() {
            let url = base.appendingPathComponent(clip.assetFile)
            let asset = AVURLAsset(url: url)
            guard let src = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let assetDur = try await asset.load(.duration)
            let natural = try await src.load(.naturalSize)
            let pref = try await src.load(.preferredTransform)
            let inT = CMTime(seconds: clip.inPoint, preferredTimescale: 600)
            let dur = CMTimeMinimum(CMTime(seconds: clip.duration, preferredTimescale: 600), CMTimeSubtract(assetDur, inT))
            guard dur.seconds > 0.05 else { continue }
            let track = i % 2 == 0 ? vA : vB
            // Overlap for cross dissolves.
            var insertAt = cursor
            if clip.transition == .crossDissolve, i > 0 { insertAt = CMTimeMaximum(.zero, CMTimeSubtract(cursor, fade)) }
            try track.insertTimeRange(CMTimeRange(start: inT, duration: dur), of: src, at: insertAt)
            var range = CMTimeRange(start: insertAt, duration: dur)
            if abs(clip.speed - 1) > 0.01 {
                let scaled = CMTime(seconds: dur.seconds / clip.speed, preferredTimescale: 600)
                track.scaleTimeRange(range, toDuration: scaled)
                range = CMTimeRange(start: insertAt, duration: scaled)
            }
            placed.append((track, range, clip, natural, pref))
            cursor = range.end
        }
        guard !placed.isEmpty else { throw AssemblyError.emptyTimeline }

        // One instruction per clip segment with layer instructions for A/B tracks.
        for (i, item) in placed.enumerated() {
            let inst = AVMutableVideoCompositionInstruction()
            inst.timeRange = CMTimeRange(start: i == 0 ? .zero : item.range.start, end: item.range.end)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: item.track)
            layer.setTransform(fitTransform(natural: item.natural, preferred: item.transform, render: renderSize, crop: item.clip.crop), at: item.range.start)
            if item.clip.transition == .fadeBlack {
                layer.setOpacityRamp(fromStartOpacity: 0, toEndOpacity: 1, timeRange: CMTimeRange(start: item.range.start, duration: CMTimeMinimum(fade, item.range.duration)))
            }
            if !item.clip.opacityKeys.isEmpty {
                let keys = item.clip.opacityKeys.sorted { $0.time < $1.time }
                for k in 1..<max(keys.count, 1) where keys.count > 1 {
                    let a = keys[k - 1], b = keys[k]
                    layer.setOpacityRamp(fromStartOpacity: Float(a.value), toEndOpacity: Float(b.value),
                                         timeRange: CMTimeRange(start: CMTimeAdd(item.range.start, CMTime(seconds: a.time, preferredTimescale: 600)),
                                                                duration: CMTime(seconds: b.time - a.time, preferredTimescale: 600)))
                }
            }
            var layers = [layer]
            if i > 0, item.clip.transition == .crossDissolve {
                let prev = placed[i - 1]
                let out = AVMutableVideoCompositionLayerInstruction(assetTrack: prev.track)
                out.setTransform(fitTransform(natural: prev.natural, preferred: prev.transform, render: renderSize, crop: prev.clip.crop), at: item.range.start)
                out.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: CMTimeRange(start: item.range.start, end: prev.range.end))
                layers.append(out)
            }
            inst.layerInstructions = layers
            instructions.append(inst)
        }
        // Make instructions contiguous and non-overlapping.
        // A dissolve's overlap belongs to the incoming clip's instruction (which carries both layers).
        var fixed: [AVMutableVideoCompositionInstruction] = []
        for inst in instructions {
            if let last = fixed.last, last.timeRange.end > inst.timeRange.start {
                last.timeRange = CMTimeRange(start: last.timeRange.start, end: inst.timeRange.start)
                if last.timeRange.duration <= .zero { fixed.removeLast() }
            }
            if let last = fixed.last, last.timeRange.end < inst.timeRange.start {
                inst.timeRange = CMTimeRange(start: last.timeRange.end, end: inst.timeRange.end)   // close gaps
            }
            fixed.append(inst)
        }
        let video = AVMutableVideoComposition()
        video.instructions = fixed
        video.renderSize = renderSize
        video.frameDuration = CMTime(value: 1, timescale: CMTimeScale(settings.fps))

        // Audio: one composition track per timeline audio clip (keeps per-clip volume ramps simple).
        var params: [AVMutableAudioMixInputParameters] = []
        for kind in [TrackKind.dialogue, .music, .effects] {
            guard let tr = t.track(kind), !tr.muted else { continue }
            for clip in tr.clips where !clip.assetFile.isEmpty {
                let asset = AVURLAsset(url: base.appendingPathComponent(clip.assetFile))
                guard let src = try await asset.loadTracks(withMediaType: .audio).first else { continue }
                let assetDur = try await asset.load(.duration)
                let at = CMTime(seconds: clip.start, preferredTimescale: 600)
                guard at < cursor else { continue }
                var dur = CMTimeMinimum(CMTime(seconds: clip.duration, preferredTimescale: 600), assetDur)
                dur = CMTimeMinimum(dur, CMTimeSubtract(cursor, at))
                guard let a = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                // Looping beds (music/ambience) shorter than the slot are repeated.
                var filled = CMTime.zero
                while filled < dur {
                    let piece = CMTimeMinimum(assetDur, CMTimeSubtract(dur, filled))
                    try a.insertTimeRange(CMTimeRange(start: .zero, duration: piece), of: src, at: CMTimeAdd(at, filled))
                    filled = CMTimeAdd(filled, piece)
                    if kind == .dialogue { break }
                }
                let p = AVMutableAudioMixInputParameters(track: a)
                let gain = Float(clip.volume * tr.gain)
                if clip.volumeKeys.count > 1 {
                    let keys = clip.volumeKeys.sorted { $0.time < $1.time }
                    for k in 1..<keys.count {
                        p.setVolumeRamp(fromStartVolume: Float(keys[k - 1].value) * Float(tr.gain), toEndVolume: Float(keys[k].value) * Float(tr.gain),
                                        timeRange: CMTimeRange(start: CMTimeAdd(at, CMTime(seconds: keys[k - 1].time, preferredTimescale: 600)),
                                                               duration: CMTime(seconds: keys[k].time - keys[k - 1].time, preferredTimescale: 600)))
                    }
                } else { p.setVolume(gain, at: at) }
                params.append(p)
            }
        }
        let mix = AVMutableAudioMix(); mix.inputParameters = params

        // Titles & subtitles via Core Animation.
        let overlays = textOverlays(t, size: renderSize, duration: cursor.seconds)
        if !overlays.sublayers.isNilOrEmpty {
            let parent = CALayer(); parent.frame = CGRect(origin: .zero, size: renderSize)
            let videoLayer = CALayer(); videoLayer.frame = parent.frame
            parent.addSublayer(videoLayer); parent.addSublayer(overlays)
            video.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
        }
        return Built(composition: comp, video: video, audioMix: mix)
    }

    static func fitTransform(natural: CGSize, preferred: CGAffineTransform, render: CGSize, crop: Double) -> CGAffineTransform {
        let oriented = CGRect(origin: .zero, size: natural).applying(preferred)
        let w = abs(oriented.width), h = abs(oriented.height)
        let s = max(render.width / w, render.height / h) * CGFloat(1 + crop)
        var t = preferred.concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
        t = t.concatenating(CGAffineTransform(scaleX: s, y: s))
        return t.concatenating(CGAffineTransform(translationX: (render.width - w * s) / 2, y: (render.height - h * s) / 2))
    }

    static func textOverlays(_ t: Timeline, size: CGSize, duration: Double) -> CALayer {
        let root = CALayer(); root.frame = CGRect(origin: .zero, size: size)
        func add(_ text: String, start: Double, dur: Double, title: Bool) {
            let l = CATextLayer()
            l.string = text
            l.font = UIFont(name: title ? "Georgia-Bold" : "Helvetica-Bold", size: 10)
            l.fontSize = title ? size.height * 0.08 : size.height * 0.042
            l.alignmentMode = .center
            l.isWrapped = true
            l.contentsScale = 2
            l.foregroundColor = title ? UIColor(red: 0.95, green: 0.84, blue: 0.5, alpha: 1).cgColor : UIColor.white.cgColor
            l.shadowOpacity = 0.9; l.shadowRadius = 4; l.shadowOffset = .zero
            l.frame = title ? CGRect(x: size.width * 0.08, y: size.height * 0.42, width: size.width * 0.84, height: size.height * 0.2)
                            : CGRect(x: size.width * 0.08, y: size.height * 0.05, width: size.width * 0.84, height: size.height * 0.14)
            l.opacity = 0
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = [0, 1, 1, 0]; a.keyTimes = [0, 0.1, 0.9, 1]
            a.beginTime = start <= 0 ? AVCoreAnimationBeginTimeAtZero : start
            a.duration = max(dur, 0.5); a.isRemovedOnCompletion = false; a.fillMode = .forwards
            l.add(a, forKey: "fade")
            root.addSublayer(l)
        }
        for c in t.track(.titles)?.clips ?? [] where c.text != nil && c.start < duration { add(c.text!, start: c.start, dur: c.duration, title: true) }
        if !(t.track(.subtitles)?.muted ?? true) {
            for c in t.track(.subtitles)?.clips ?? [] where c.text != nil && c.start < duration { add(c.text!, start: c.start, dur: c.duration, title: false) }
        }
        return root
    }

    static func preset(for s: ExportSettings) -> String {
        switch (s.codec, s.resolution) {
        case (.hevc, .uhd): AVAssetExportPresetHEVC3840x2160
        case (.hevc, _): AVAssetExportPresetHEVC1920x1080
        case (.h264, .uhd): AVAssetExportPreset3840x2160
        case (.h264, .p1080): AVAssetExportPreset1920x1080
        case (.h264, .p720): AVAssetExportPreset1280x720
        }
    }

    /// Capability check on this device before exporting (spec §19).
    static func check(_ built: Built, settings: ExportSettings) async -> String? {
        if let issue = settings.validate().first { return issue }
        let presetName = preset(for: settings)
        guard AVAssetExportSession.allExportPresets().contains(presetName) else { return "Preset \(presetName) is not available." }
        let fileType: AVFileType = settings.container == .mp4 ? .mp4 : .mov
        let ok = await AVAssetExportSession.compatibility(ofExportPreset: presetName, with: built.composition, outputFileType: fileType)
        return ok ? nil : "\(settings.codec.rawValue) \(settings.resolution.rawValue) \(settings.container.rawValue) is not supported for this composition."
    }

    static func export(_ t: Timeline, base: URL, settings: ExportSettings, to out: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let built = try await build(t, base: base, settings: settings)
        if let problem = await check(built, settings: settings) { throw AssemblyError.incompatible(problem) }
        guard let session = AVAssetExportSession(asset: built.composition, presetName: preset(for: settings)) else { throw AssemblyError.export("session") }
        session.videoComposition = built.video
        session.audioMix = built.audioMix
        session.shouldOptimizeForNetworkUse = true
        try? FileManager.default.removeItem(at: out)
        let poll = Task { while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(nanoseconds: 250_000_000) } }
        defer { poll.cancel() }
        do { try await session.export(to: out, as: settings.container == .mp4 ? .mp4 : .mov) }
        catch { throw AssemblyError.export(error.localizedDescription) }
        progress(1)
    }

    /// Render a mono float buffer to an .m4a/.wav file usable by AVFoundation.
    static func writeWAV(_ samples: [Float], rate: Int, to url: URL) throws { try AppPaths.write(WAV.encode(samples, sampleRate: rate), to: url) }
}

extension AVAssetExportSession {
    static func compatibility(ofExportPreset preset: String, with asset: AVAsset, outputFileType: AVFileType) async -> Bool {
        await withCheckedContinuation { c in
            determineCompatibility(ofExportPreset: preset, with: asset, outputFileType: outputFileType) { c.resume(returning: $0) }
        }
    }
}

extension Optional where Wrapped: Collection {
    var isNilOrEmpty: Bool { self?.isEmpty ?? true }
}
