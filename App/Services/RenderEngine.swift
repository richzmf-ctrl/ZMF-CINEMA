// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Mobile rendering engine (spec §13). Replaces Mago's ComfyUI/CUDA video models with
// native backends that genuinely run on iPhone:
//   B  Image-to-motion: procedural camera moves + keyframe dissolve + procedural face animation
//      (viseme mouth, blinks) rendered with Core Graphics into AVAssetWriter. LABELLED procedural.
//   C  Live-action transformation: Vision person segmentation + Core Image background
//      replacement / grading / shadow on the user's own footage.
//   E  Hybrid: C plus a segmented digital co-star still composited into the plate.
//   D  Local video generation: unsupported on target hardware (see docs) — never faked.

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision
import ZMFCore

enum RenderError: LocalizedError {
    case noFrame, writer(String), noFootage, unsupportedBackend(String), cancelled
    var errorDescription: String? {
        switch self {
        case .noFrame: "This shot has no start frame yet. Generate a storyboard frame or import an image."
        case .writer(let s): "Video writer failed: \(s)"
        case .noFootage: "This live-action shot has no imported footage."
        case .unsupportedBackend(let s): s
        case .cancelled: "Render cancelled."
        }
    }
}

struct FaceRig {
    var mouthCenter: CGPoint      // in image pixel coords (origin top-left)
    var mouthWidth: CGFloat
    var leftEye: CGRect
    var rightEye: CGRect
    var skin: UIColor

    /// Detect one face with Vision; nil if none found (then no facial animation is drawn).
    static func detect(_ image: CGImage) -> FaceRig? {
        let req = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: image).perform([req])
        guard let face = req.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let lm = face.landmarks,
              let lips = lm.outerLips, let le = lm.leftEye, let re = lm.rightEye else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        func pts(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] { r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) } }
        func bounds(_ p: [CGPoint]) -> CGRect {
            let xs = p.map(\.x), ys = p.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
        let lb = bounds(pts(lips))
        let skinPoint = CGPoint(x: lb.midX, y: max(0, lb.minY - lb.height * 1.2))
        return FaceRig(mouthCenter: CGPoint(x: lb.midX, y: lb.midY), mouthWidth: lb.width, leftEye: bounds(pts(le)).insetBy(dx: -3, dy: -3),
                       rightEye: bounds(pts(re)).insetBy(dx: -3, dy: -3), skin: image.color(at: skinPoint) ?? .brown)
    }
}

extension CGImage {
    func color(at p: CGPoint) -> UIColor? {
        guard let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(self, in: CGRect(x: -p.x, y: -(CGFloat(height) - p.y), width: CGFloat(width), height: CGFloat(height)))
        guard let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return UIColor(red: CGFloat(d[0]) / 255, green: CGFloat(d[1]) / 255, blue: CGFloat(d[2]) / 255, alpha: 1)
    }
}

enum ColorGrade: String, CaseIterable, Codable {
    case none = "None", teal = "Teal & Orange", noir = "Noir", warm = "Warm Holiday", bleach = "Bleach Bypass", cool = "Cool Night", vintage = "Vintage"
    func apply(_ img: CIImage) -> CIImage {
        switch self {
        case .none: return img
        case .noir: let f = CIFilter.photoEffectNoir(); f.inputImage = img; return f.outputImage ?? img
        case .vintage: let f = CIFilter.photoEffectTransfer(); f.inputImage = img; return f.outputImage ?? img
        case .warm: let f = CIFilter.temperatureAndTint(); f.inputImage = img; f.neutral = CIVector(x: 6500, y: 0); f.targetNeutral = CIVector(x: 4800, y: 10); return f.outputImage ?? img
        case .cool: let f = CIFilter.temperatureAndTint(); f.inputImage = img; f.neutral = CIVector(x: 6500, y: 0); f.targetNeutral = CIVector(x: 9000, y: -10); return f.outputImage ?? img
        case .bleach:
            let c = CIFilter.colorControls(); c.inputImage = img; c.saturation = 0.45; c.contrast = 1.25
            return c.outputImage ?? img
        case .teal:
            let c = CIFilter.colorControls(); c.inputImage = img; c.saturation = 1.15; c.contrast = 1.08
            let m = CIFilter.colorMatrix(); m.inputImage = c.outputImage
            m.rVector = CIVector(x: 1.05, y: 0, z: 0, w: 0); m.gVector = CIVector(x: 0, y: 0.98, z: 0.02, w: 0); m.bVector = CIVector(x: 0, y: 0.05, z: 1.05, w: 0)
            m.biasVector = CIVector(x: 0.01, y: 0, z: 0.02, w: 0)
            return m.outputImage ?? img
        }
    }
}

struct ShotRenderRequest {
    var shot: Shot
    var output: URL
    var size: CGSize
    var fps: Int32 = 24
    var startFrame: CGImage?
    var endFrame: CGImage?
    var dialogueText: String
    var dialogueAudio: [(samples: [Float], rate: Int, offset: Double)]
    var grade: ColorGrade = .none
    var footage: URL?
    var background: CGImage?
    var coStar: CGImage?
}

enum RenderEngine {
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    static func outputSize(profile: RenderProfile, aspect: AspectRatio) -> CGSize {
        var e = ExportSettings(); e.aspect = aspect
        e.resolution = profile.exportHeight >= 2160 ? .uhd : (profile.exportHeight >= 1080 ? .p1080 : .p720)
        var s = e.renderSize()
        if profile == .quickPreview { s = (s.width * 480 / max(s.height, 1) / 2 * 2, 480) }
        if aspect == .vertical && profile == .quickPreview { s = (480, 854) }
        return CGSize(width: s.width, height: s.height)
    }

    // MARK: Backend B — image-to-motion (procedural)

    static func renderImageToMotion(_ r: ShotRenderRequest, progress: (Double) -> Void) async throws {
        guard let start = r.startFrame else { throw RenderError.noFrame }
        try? FileManager.default.removeItem(at: r.output)
        let writer = try AVAssetWriter(outputURL: r.output, fileType: .mov)
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(r.size.width), AVVideoHeightKey: Int(r.size.height)]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(r.size.width), kCVPixelBufferHeightKey as String: Int(r.size.height)])
        writer.add(input)
        guard writer.startWriting() else { throw RenderError.writer(writer.error?.localizedDescription ?? "start") }
        writer.startSession(atSourceTime: .zero)

        let duration = max(r.shot.duration, r.dialogueAudio.map { $0.offset + Double($0.samples.count) / Double($0.rate) }.max() ?? 0)
        let frames = Int(duration * Double(r.fps))
        let rig = FaceRig.detect(start)
        // Viseme track from all dialogue lines placed at their offsets.
        var visemes: [VisemeFrame] = []
        for a in r.dialogueAudio {
            visemes += LipSync.track(text: r.dialogueText, samples: a.samples, sampleRate: a.rate, fps: Double(r.fps)).map { VisemeFrame(time: $0.time + a.offset, viseme: $0.viseme, open: $0.open) }
        }
        let blinks = LipSync.blinks(duration: duration, seed: UInt64(abs(r.shot.code.hashValue) % 1000))
        let graded = gradedCG(start, r.grade)
        let gradedEnd = r.endFrame.map { gradedCG($0, r.grade) }
        let focus = rig.map { CGPoint(x: $0.mouthCenter.x / CGFloat(start.width), y: $0.mouthCenter.y / CGFloat(start.height) - 0.08) } ?? CGPoint(x: 0.5, y: 0.45)

        for i in 0..<frames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            let t = Double(i) / Double(r.fps)
            let p = duration > 0 ? t / duration : 0
            // Face layer: start frame (optionally dissolving to end frame) + mouth/eyes.
            let open = visemes.last(where: { $0.time <= t && t - $0.time < 0.1 })?.open ?? 0.02
            let blinking = blinks.contains { t >= $0 && t < $0 + 0.12 }
            guard let face = faceFrame(graded, end: gradedEnd, mix: smooth(p), rig: rig, open: open, blink: blinking) else { continue }
            guard let pool = adaptor.pixelBufferPool else { throw RenderError.writer("pixel buffer pool") }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let buffer = pb else { continue }
            draw(face, into: buffer, size: r.size, move: r.shot.move, progress: p, time: t, focus: focus)
            _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: r.fps))
            if i % 6 == 0 { progress(Double(i) / Double(max(frames, 1))) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw RenderError.writer(writer.error?.localizedDescription ?? "finish") }
        progress(1)
    }

    static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    static func gradedCG(_ img: CGImage, _ g: ColorGrade) -> CGImage {
        guard g != .none else { return img }
        let ci = g.apply(CIImage(cgImage: img))
        return ciContext.createCGImage(ci, from: CGRect(x: 0, y: 0, width: img.width, height: img.height)) ?? img
    }

    /// Image-space procedural face animation (labelled "procedural" in the UI).
    static func faceFrame(_ start: CGImage, end: CGImage?, mix: Double, rig: FaceRig?, open: Double, blink: Bool) -> CGImage? {
        let w = start.width, h = start.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(start, in: rect)
        if let e = end, mix > 0.01 { ctx.setAlpha(CGFloat(mix)); ctx.draw(e, in: rect); ctx.setAlpha(1) }
        if let rig {
            // CG origin is bottom-left; rig is top-left.
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
            if open > 0.05 {
                let mw = rig.mouthWidth * CGFloat(0.55 + 0.25 * open)
                let mh = rig.mouthWidth * CGFloat(0.42 * open)
                let r = CGRect(x: rig.mouthCenter.x - mw / 2, y: rig.mouthCenter.y - mh / 2, width: mw, height: mh)
                ctx.setFillColor(UIColor(red: 0.18, green: 0.05, blue: 0.06, alpha: 0.92).cgColor)
                ctx.fillEllipse(in: r)
                if open > 0.4 {
                    ctx.setFillColor(UIColor(white: 0.92, alpha: 0.8).cgColor)
                    ctx.fillEllipse(in: CGRect(x: r.minX + mw * 0.2, y: r.minY, width: mw * 0.6, height: mh * 0.22))
                }
            }
            if blink {
                ctx.setFillColor(rig.skin.cgColor)
                ctx.fillEllipse(in: rig.leftEye); ctx.fillEllipse(in: rig.rightEye)
            }
        }
        return ctx.makeImage()
    }

    /// Procedural camera move: aspect-fill the frame then scale/translate per CameraMove.
    static func draw(_ img: CGImage, into pb: CVPixelBuffer, size: CGSize, move: CameraMove, progress p: Double, time t: Double, focus: CGPoint) {
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.setFillColor(UIColor.black.cgColor); ctx.fill(CGRect(origin: .zero, size: size))
        ctx.interpolationQuality = .high
        let iw = CGFloat(img.width), ih = CGFloat(img.height)
        let base = max(size.width / iw, size.height / ih)
        let e = smooth(p)
        var zoom: CGFloat = 1.04, dx: CGFloat = 0, dy: CGFloat = 0
        switch move {
        case .locked: zoom = 1.04 + CGFloat(0.02 * e)
        case .pushIn: zoom = 1.0 + CGFloat(0.2 * e)
        case .pullOut: zoom = 1.2 - CGFloat(0.2 * e)
        case .panLeft: zoom = 1.18; dx = CGFloat(0.08 - 0.16 * e)
        case .panRight: zoom = 1.18; dx = CGFloat(-0.08 + 0.16 * e)
        case .tracking: zoom = 1.14; dx = CGFloat(-0.06 + 0.12 * e); dy = CGFloat(sin(t * 4.2) * 0.004)
        case .handheld:
            zoom = 1.1
            dx = CGFloat(sin(t * 1.7) * 0.008 + sin(t * 4.1) * 0.004); dy = CGFloat(cos(t * 1.3) * 0.007 + sin(t * 5.3) * 0.003)
        case .crane: zoom = 1.16; dy = CGFloat(0.07 - 0.14 * e)
        }
        let s = base * zoom
        let w = iw * s, h = ih * s
        // Centre on the focus point (face) but keep the frame covered.
        var x = size.width / 2 - focus.x * w + dx * w
        var y = size.height / 2 - (1 - focus.y) * h + dy * h
        x = min(0, max(size.width - w, x)); y = min(0, max(size.height - h, y))
        ctx.draw(img, in: CGRect(x: x, y: y, width: w, height: h))
    }

    // MARK: Backend C/E — live-action transformation & hybrid compositing

    static func renderLiveAction(_ r: ShotRenderRequest, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let src = r.footage else { throw RenderError.noFootage }
        let asset = AVURLAsset(url: src)
        let duration = try await asset.load(.duration)
        let bg = r.background.map { CIImage(cgImage: $0) }
        let co = r.coStar.map { CIImage(cgImage: $0) }
        let coMask = r.coStar.flatMap { personMask(for: CIImage(cgImage: $0)) }
        let grade = r.grade
        let renderSize = r.size
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            var frame = request.sourceImage.clampedToExtent().cropped(to: request.sourceImage.extent)
            let extent = frame.extent
            if let bg, let mask = personMask(for: frame) {
                let scaledBG = aspectFill(bg, to: extent)
                // Soft shadow under the performer.
                let shadow = mask.applyingGaussianBlur(sigma: 18).transformed(by: CGAffineTransform(translationX: 12, y: -10))
                let darkened = scaledBG.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: scaledBG,
                    kCIInputImageKey: CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.35)).cropped(to: extent)])
                let bgWithShadow = darkened.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: scaledBG, kCIInputMaskImageKey: shadow])
                // Colour-match the plate to the background's average.
                let matched = colorMatch(frame, to: scaledBG)
                frame = matched.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bgWithShadow, kCIInputMaskImageKey: mask])
            }
            if let co, let coMask {
                // Digital co-star placed on the right third (composited still — labelled).
                let target = CGRect(x: extent.width * 0.58, y: 0, width: extent.width * 0.4, height: extent.height * 0.85)
                let placed = aspectFit(co, into: target)
                let placedMask = aspectFit(coMask, into: target)
                frame = placed.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: frame, kCIInputMaskImageKey: placedMask])
            }
            frame = grade.apply(frame).cropped(to: extent)
            request.finish(with: frame, context: nil)
        }
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: r.fps)
        try? FileManager.default.removeItem(at: r.output)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVCHighestQuality) else { throw RenderError.writer("export session") }
        export.videoComposition = composition
        export.timeRange = CMTimeRange(start: .zero, duration: min(duration, CMTime(seconds: max(r.shot.duration, 1) + 60, preferredTimescale: 600)))
        let task = Task { while !Task.isCancelled { progress(Double(export.progress)); try? await Task.sleep(nanoseconds: 300_000_000) } }
        defer { task.cancel() }
        try await export.export(to: r.output, as: .mov)
        progress(1)
    }

    static func personMask(for image: CIImage) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(ciImage: image)
        guard (try? handler.perform([req])) != nil, let pb = req.results?.first?.pixelBuffer else { return nil }
        let m = CIImage(cvPixelBuffer: pb)
        let sx = image.extent.width / m.extent.width, sy = image.extent.height / m.extent.height
        return m.transformed(by: CGAffineTransform(scaleX: sx, y: sy)).transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
    }

    static func aspectFill(_ img: CIImage, to rect: CGRect) -> CIImage {
        let s = max(rect.width / img.extent.width, rect.height / img.extent.height)
        let t = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        return t.transformed(by: CGAffineTransform(translationX: rect.midX - t.extent.midX, y: rect.midY - t.extent.midY)).cropped(to: rect)
    }

    static func aspectFit(_ img: CIImage, into rect: CGRect) -> CIImage {
        let s = min(rect.width / img.extent.width, rect.height / img.extent.height)
        let t = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        return t.transformed(by: CGAffineTransform(translationX: rect.midX - t.extent.midX, y: rect.minY - t.extent.minY))
    }

    /// Simple colour matching: shift the plate's average colour 35% toward the background's.
    static func colorMatch(_ img: CIImage, to ref: CIImage) -> CIImage {
        func avg(_ i: CIImage) -> CIColor? {
            let f = CIFilter.areaAverage(); f.inputImage = i; f.extent = i.extent
            guard let out = f.outputImage else { return nil }
            var px = [UInt8](repeating: 0, count: 4)
            ciContext.render(out, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            return CIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255)
        }
        guard let a = avg(img), let b = avg(ref) else { return img }
        let k: CGFloat = 0.35
        let m = CIFilter.colorMatrix(); m.inputImage = img
        m.biasVector = CIVector(x: (b.red - a.red) * k, y: (b.green - a.green) * k, z: (b.blue - a.blue) * k, w: 0)
        return m.outputImage ?? img
    }

    /// Cut-out of a still (e.g. a digital actor reference) using person segmentation.
    static func cutout(_ image: CGImage) -> CGImage? {
        let ci = CIImage(cgImage: image)
        guard let mask = personMask(for: ci) else { return nil }
        let out = ci.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask])
        return ciContext.createCGImage(out, from: ci.extent)
    }

    /// Lanczos upscale (non-AI). Used by the Cinematic profile; always labelled.
    static func upscale(_ img: CGImage, factor: CGFloat) -> CGImage {
        let f = CIFilter.lanczosScaleTransform(); f.inputImage = CIImage(cgImage: img); f.scale = Float(factor); f.aspectRatio = 1
        guard let out = f.outputImage, let cg = ciContext.createCGImage(out, from: out.extent) else { return img }
        return cg
    }

    /// Poster frame for library thumbnails.
    static func thumbnail(_ url: URL, at seconds: Double = 1) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        guard let result = try? await gen.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { return nil }
        return UIImage(cgImage: result.image)
    }
}
