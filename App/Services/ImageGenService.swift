// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Rendering Backend A — local image generation with Apple's Core ML Stable Diffusion pipeline
// (vendored ml-stable-diffusion, MIT). Character references, environments, props, storyboard
// start/end frames. Native output is 512×512; anything larger is resampled and labelled.

import CoreGraphics
import CoreML
import Foundation
import StableDiffusion
import UIKit
import ZMFCore

enum ImageGenError: LocalizedError {
    case noModel, failed, safety
    var errorDescription: String? {
        switch self {
        case .noModel: "No image model installed. Install Stable Diffusion 2.1 base in Model Center."
        case .failed: "Image generation produced no image."
        case .safety: "The image was blocked by the model's safety checker."
        }
    }
}

actor ImageGenService {
    static let shared = ImageGenService()
    private var pipeline: StableDiffusionPipeline?
    private var loadedPath: String?
    private(set) var lastStats = ""

    func unload() { pipeline?.unloadResources(); pipeline = nil; loadedPath = nil }

    private func ensure(_ dir: URL) throws -> StableDiffusionPipeline {
        if let p = pipeline, loadedPath == dir.path { return p }
        unload()
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine      // split-einsum models target the ANE
        let p = try StableDiffusionPipeline(resourcesAt: dir, controlNet: [], configuration: config,
                                            disableSafety: false, reduceMemory: true)
        try p.loadResources()
        pipeline = p; loadedPath = dir.path
        return p
    }

    /// Generate one image, optionally img2img from a start image (continuity reference).
    func generate(prompt: String, negative: String = "blurry, deformed, extra limbs, watermark, text, lowres",
                  profile: RenderProfile, seed: UInt32, startImage: CGImage? = nil, strength: Float = 0.55,
                  modelDir: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> CGImage {
        try await ResourceCoordinator.shared.acquire(.image)
        let started = Date()
        let p = try ensure(modelDir)
        var cfg = StableDiffusionPipeline.Configuration(prompt: String(prompt.prefix(300)))
        cfg.negativePrompt = negative
        cfg.stepCount = profile.diffusionSteps
        cfg.guidanceScale = profile.guidanceScale
        cfg.seed = seed
        cfg.schedulerType = .dpmSolverMultistepScheduler
        cfg.disableSafety = false
        if let s = startImage {
            cfg.startingImage = s.resized(to: CGSize(width: 512, height: 512))
            cfg.strength = strength
        }
        let steps = Double(cfg.stepCount)
        let images = try p.generateImages(configuration: cfg) { prog in
            progress(Double(prog.step) / max(steps, 1))
            return !Task.isCancelled
        }
        guard let first = images.first else { throw ImageGenError.failed }
        guard let img = first else { throw ImageGenError.safety }
        lastStats = String(format: "SD 2.1 · %d steps · %.1f s", cfg.stepCount, Date().timeIntervalSince(started))
        return img
    }
}

extension CGImage {
    func resized(to size: CGSize) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        // Aspect-fill crop.
        let s = max(size.width / CGFloat(width), size.height / CGFloat(height))
        let w = CGFloat(width) * s, h = CGFloat(height) * s
        ctx.draw(self, in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }

    func pngData() -> Data? { UIImage(cgImage: self).pngData() }
}
