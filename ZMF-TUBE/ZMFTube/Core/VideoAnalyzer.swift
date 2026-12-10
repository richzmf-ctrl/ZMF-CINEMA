import Foundation
import AVFoundation
import Vision
import Speech
import UIKit

enum AnalysisError: LocalizedError {
    case noVideoTrack, noAudioTrack, speechNotAuthorized, onDeviceSpeechUnavailable, cancelled
    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "This file has no video track AVFoundation can decode."
        case .noAudioTrack: return "No audio track to transcribe."
        case .speechNotAuthorized: return "Speech recognition permission was not granted."
        case .onDeviceSpeechUnavailable: return "On-device speech recognition is not available for this language on this iPhone. ZMF TUBE will not send audio to Apple servers."
        case .cancelled: return "Cancelled."
        }
    }
}

/// JARVIS Visual Understanding — sequential, low-memory analysis with Apple frameworks.
enum VideoAnalyzer {
    private static let sampleInterval: Double = 0.5
    private static let cutThreshold: Double = 0.42

    /// Luminance + chroma histogram of a small frame (48 bins).
    private static func histogram(_ image: CGImage) -> (hist: [Double], brightness: Double) {
        let w = 64, h = 36
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        var hist = [Double](repeating: 0, count: 48)
        var bright: Double = 0
        pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            hist[r >> 4] += 1
            hist[16 + (g >> 4)] += 1
            hist[32 + (b >> 4)] += 1
            bright += 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
        }
        let n = Double(w * h)
        return (hist.map { $0 / n }, bright / n / 255.0)
    }

    private static func distance(_ a: [Double], _ b: [Double]) -> Double {
        var d = 0.0
        for i in 0..<min(a.count, b.count) { d += abs(a[i] - b[i]) }
        return d / 3.0  // each channel sums to 1 → max L1 = 2 per channel
    }

    struct KeyframeFindings {
        var faces = 0, bodies = 0
        var labels: [String] = []
        var confidence = 0.0
    }

    static func inspectKeyframe(_ image: CGImage) -> KeyframeFindings {
        var f = KeyframeFindings()
        let faces = VNDetectFaceRectanglesRequest()
        let bodies = VNDetectHumanBodyPoseRequest()
        let classify = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([faces, bodies, classify])
            f.faces = faces.results?.count ?? 0
            f.bodies = bodies.results?.count ?? 0
            let cls = (classify.results ?? []).filter { $0.confidence > 0.25 }.prefix(6)
            f.labels = cls.map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
            let faceConf = (faces.results ?? []).map { Double($0.confidence) }
            let clsConf = cls.map { Double($0.confidence) }
            let all = faceConf + clsConf
            f.confidence = all.isEmpty ? 0.2 : all.reduce(0, +) / Double(all.count)
        } catch {
            f.confidence = 0
        }
        return f
    }

    /// Full pipeline. `progress` is called on the main actor with 0...1 and a message.
    static func analyze(video: VideoItem, includeTranscript: Bool = true,
                        progress: @escaping @MainActor (Double, String) -> Void,
                        isCancelled: @escaping () -> Bool) async throws -> SceneManifest {
        guard let url = AppPaths.media(video.fileName) else { throw AnalysisError.noVideoTrack }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else { throw AnalysisError.noVideoTrack }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 160, height: 160)
        let tol = CMTime(seconds: 0.2, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        // Pass 1: shot boundaries (sequential, one tiny frame at a time).
        var cuts: [Double] = [0]
        var motionPerSample: [(Double, Double, Double)] = []   // time, diff, brightness
        var prev: [Double]? = nil
        var t = 0.0
        let steps = max(1, Int(duration / sampleInterval))
        var step = 0
        while t < duration {
            if isCancelled() { throw AnalysisError.cancelled }
            if let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                let (h, b) = histogram(img)
                if let p = prev {
                    let d = distance(p, h)
                    motionPerSample.append((t, d, b))
                    if d > cutThreshold, t - (cuts.last ?? 0) > 0.6 { cuts.append(t) }
                } else {
                    motionPerSample.append((t, 0, b))
                }
                prev = h
            }
            t += sampleInterval
            step += 1
            if step % 8 == 0 {
                let frac = Double(step) / Double(steps)
                await progress(0.05 + 0.45 * min(1, frac), "Detecting shots… \(cuts.count) so far")
            }
        }

        // Pass 2: keyframe understanding per shot.
        let keyGen = AVAssetImageGenerator(asset: asset)
        keyGen.appliesPreferredTrackTransform = true
        keyGen.maximumSize = CGSize(width: 640, height: 640)
        var shots: [ManifestShot] = []
        var sceneIndex = 0
        var lastLabels: Set<String> = []
        for (i, start) in cuts.enumerated() {
            if isCancelled() { throw AnalysisError.cancelled }
            let end = i + 1 < cuts.count ? cuts[i + 1] : duration
            let mid = (start + end) / 2
            var shot = ManifestShot(sceneIndex: 0, shotIndex: i, start: start, end: end)
            let samples = motionPerSample.filter { $0.0 > start && $0.0 < end }
            shot.motion = samples.isEmpty ? 0 : samples.map { $0.1 }.reduce(0, +) / Double(samples.count)
            shot.brightness = samples.isEmpty ? 0 : samples.map { $0.2 }.reduce(0, +) / Double(samples.count)
            shot.cameraNote = shot.motion > 0.12 ? "Moving camera or high action (heuristic)" : "Mostly static framing (heuristic)"
            if let img = try? await keyGen.image(at: CMTime(seconds: mid, preferredTimescale: 600)).image {
                let f = inspectKeyframe(img)
                shot.faceCount = f.faces
                shot.bodyCount = f.bodies
                shot.labels = f.labels
                shot.confidence = f.confidence
                shot.keyframeFileName = MediaImporter.saveJPEG(UIImage(cgImage: img), folder: AppPaths.thumbs, quality: 0.7)
            }
            // A new scene starts when the environment labels change substantially.
            let labelSet = Set(shot.labels)
            if i > 0 && !lastLabels.isEmpty && labelSet.intersection(lastLabels).isEmpty { sceneIndex += 1 }
            if !labelSet.isEmpty { lastLabels = labelSet }
            shot.sceneIndex = sceneIndex
            if shot.brightness < 0.18 { shot.labels.append("low light / night (heuristic)") }
            shot.needsReview = shot.confidence < 0.4 || (shot.faceCount == 0 && shot.bodyCount > 0)
            shots.append(shot)
            await progress(0.5 + 0.3 * Double(i + 1) / Double(cuts.count), "Understanding shot \(i + 1) of \(cuts.count)")
        }

        var manifest = SceneManifest(videoID: video.id)
        manifest.duration = duration
        manifest.shots = shots

        // Pass 3: dialogue (on-device only).
        if includeTranscript {
            await progress(0.82, "Transcribing dialogue on-device…")
            do {
                let segs = try await Transcriber.transcribe(mediaURL: url)
                manifest.transcript = segs
                manifest.transcriptionNote = segs.isEmpty ? "No speech detected." : "On-device Apple Speech, \(segs.count) segments."
                for i in manifest.shots.indices {
                    let s = manifest.shots[i]
                    manifest.shots[i].dialogue = segs.filter { $0.start < s.end && $0.end > s.start }.map { $0.text }.joined(separator: " ")
                }
            } catch {
                manifest.transcriptionNote = "Transcription skipped: \(error.localizedDescription)"
            }
        }
        await progress(1, "Scene manifest complete")
        return manifest
    }
}

enum Transcriber {
    static func authorize() async -> Bool {
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        return status == .authorized
    }

    static func extractAudio(from url: URL) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else { throw AnalysisError.noAudioTrack }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw AnalysisError.noAudioTrack }
        let out = AppPaths.work.appendingPathComponent(UUID().uuidString + ".m4a")
        try await session.export(to: out, as: .m4a)
        return out
    }

    static func transcribe(mediaURL: URL, locale: Locale = Locale(identifier: "en-US")) async throws -> [TranscriptSegment] {
        guard await authorize() else { throw AnalysisError.speechNotAuthorized }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw AnalysisError.onDeviceSpeechUnavailable
        }
        let audioURL = try await extractAudio(from: mediaURL)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = OnceFlag()
        return try await withCheckedThrowingContinuation { cont in
            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    if once.claim() { cont.resume(throwing: error) }
                    return
                }
                guard let result, result.isFinal else { return }
                if once.claim() { cont.resume(returning: group(result.bestTranscription.segments)) }
            }
            _ = task
        }
    }

    /// Groups word segments into sentence-like lines split on pauses.
    static func group(_ words: [SFTranscriptionSegment]) -> [TranscriptSegment] {
        var out: [TranscriptSegment] = []
        var cur: TranscriptSegment? = nil
        for w in words {
            let s = w.timestamp, e = w.timestamp + w.duration
            if var c = cur {
                if s - c.end > 0.8 || c.text.count > 160 {
                    out.append(c)
                    cur = TranscriptSegment(start: s, end: e, text: w.substring)
                } else {
                    c.end = e
                    c.text += " " + w.substring
                    cur = c
                }
            } else {
                cur = TranscriptSegment(start: s, end: e, text: w.substring)
            }
        }
        if let c = cur { out.append(c) }
        return out
    }
}
