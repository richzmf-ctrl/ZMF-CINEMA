import Foundation
import AVFoundation
import Vision

/// ZMF Performance DNA extraction. Reads body-pose sequences from an authorized reference video with Apple Vision.
/// This is motion/pose *extraction*, not neural actor training — the UI says so.
enum PerformanceExtractor {
    struct PoseFrame: Codable {
        var t: Double
        var joints: [String: [Double]]   // joint name → [x, y, confidence] (normalized, origin bottom-left)
    }
    struct PoseSequence: Codable {
        var fps: Double
        var frames: [PoseFrame]
    }

    static func extract(videoURL: URL, fps: Double = 6, maxFrames: Int = 360,
                        progress: @escaping @MainActor (Double) -> Void,
                        isCancelled: @escaping () -> Bool) async throws -> (poseFile: String, descriptors: PerformanceDescriptors) {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration).seconds
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 512, height: 512)
        let tol = CMTime(seconds: 0.05, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol

        let step = max(1.0 / fps, duration / Double(maxFrames))
        var frames: [PoseFrame] = []
        var t = 0.0
        var analyzed = 0
        while t < duration {
            if isCancelled() { throw AnalysisError.cancelled }
            if let img = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image {
                analyzed += 1
                let req = VNDetectHumanBodyPoseRequest()
                let handler = VNImageRequestHandler(cgImage: img, options: [:])
                try? handler.perform([req])
                if let obs = req.results?.max(by: { $0.confidence < $1.confidence }),
                   let pts = try? obs.recognizedPoints(.all) {
                    var joints: [String: [Double]] = [:]
                    for (name, p) in pts where p.confidence > 0.2 {
                        joints[name.rawValue.rawValue] = [Double(p.location.x), Double(p.location.y), Double(p.confidence)]
                    }
                    frames.append(PoseFrame(t: t, joints: joints))
                }
            }
            t += step
            if analyzed % 10 == 0 { await progress(min(0.95, t / max(duration, 0.01))) }
        }

        let seq = PoseSequence(fps: 1 / step, frames: frames)
        let name = UUID().uuidString + ".pose.json"
        try JSONEncoder().encode(seq).write(to: AppPaths.poses.appendingPathComponent(name),
                                            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let d = describe(seq, analyzed: analyzed)
        await progress(1)
        return (name, d)
    }

    static func displacement(_ a: [String: [Double]], _ b: [String: [Double]], keys: [String]? = nil) -> Double? {
        let ks = keys ?? Array(Set(a.keys).intersection(b.keys))
        var total = 0.0, n = 0
        for k in ks {
            guard let p = a[k], let q = b[k] else { continue }
            total += hypot(p[0] - q[0], p[1] - q[1]); n += 1
        }
        return n == 0 ? nil : total / Double(n)
    }

    static func describe(_ seq: PoseSequence, analyzed: Int) -> PerformanceDescriptors {
        var motion: [Double] = [], head: [Double] = [], hands: [Double] = [], upright: [Double] = []
        let headKeys = ["head_joint", "left_eye_joint", "right_eye_joint", "left_ear_joint", "right_ear_joint"]
        let handKeys = ["left_hand_joint", "right_hand_joint"]
        for i in 1..<max(1, seq.frames.count) {
            let a = seq.frames[i - 1].joints, b = seq.frames[i].joints
            if let m = displacement(a, b) { motion.append(m) }
            if let h = displacement(a, b, keys: headKeys) { head.append(h) }
            if let h = displacement(a, b, keys: handKeys) { hands.append(h) }
        }
        for f in seq.frames {
            if let neck = f.joints["neck_1_joint"], let root = f.joints["root"] {
                let dx = abs(neck[0] - root[0]), dy = abs(neck[1] - root[1])
                upright.append(dy / max(0.0001, hypot(dx, dy)))
            }
        }
        func avg(_ x: [Double]) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }
        let m = avg(motion) * seq.fps, h = avg(head) * seq.fps, hd = avg(hands) * seq.fps, u = avg(upright)
        // Tempo: share of frame-steps with noticeable movement.
        let tempo = motion.isEmpty ? 0 : Double(motion.filter { $0 * seq.fps > 0.05 }.count) / Double(motion.count)
        var words: [String] = []
        words.append(m > 0.25 ? "highly physical" : m > 0.08 ? "moderately animated" : "still and contained")
        words.append(hd > 0.3 ? "expressive hands" : "economical gestures")
        words.append(h > 0.15 ? "lively head movement" : "steady head")
        words.append(u > 0.9 ? "upright posture" : u > 0.7 ? "relaxed posture" : "leaning / slouched posture")
        return PerformanceDescriptors(framesAnalyzed: analyzed, framesWithBody: seq.frames.count, motionEnergy: m,
                                      headMovement: h, handMovement: hd, postureUpright: u, tempo: tempo,
                                      summary: words.joined(separator: ", "))
    }
}
