// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Voice Studio engine (spec §11).
//  • Voice cloning: MOSS-TTS-Nano-100M (Core ML, Apache-2.0) conditioned on the actor's own
//    cleaned natural-speech recording — no fixed script and no transcript needed.
//  • Standard TTS: AVSpeechSynthesizer, always reported as `.systemTTS` ("not cloning").
// Recordings and reference codes stay in the actor's sandbox folder; deleting the voice or
// revoking consent deletes them.

import AVFoundation
import Foundation
import MossTTSNano
import ZMFCore

struct DeliveryControls: Codable, Hashable {
    var emotion: String = "neutral"
    var speed: Double = 1.0       // 0.7…1.3
    var pitch: Double = 0         // semitones −4…+4 (applied jointly with speed by resampling)
    var volume: Double = 1.0
    var whisper = false
    var shout = false
    var pauseBefore: Double = 0.15
    var pauseAfter: Double = 0.25
    var pronunciation: [String: String] = [:]   // word → respelling
    var intensity: Double = 0.5

    /// Text shaping that conveys emotion/intensity to the TTS model through punctuation.
    func shapedText(_ text: String) -> String {
        var t = text
        for (w, r) in pronunciation { t = t.replacingOccurrences(of: w, with: r, options: [.caseInsensitive]) }
        if shout || intensity > 0.8 { t = t.replacingOccurrences(of: ".", with: "!") }
        if emotion.lowercased().contains("sad") || emotion.lowercased().contains("hesitant") { t = t.replacingOccurrences(of: ", ", with: "… ") }
        return t
    }
}

enum VoiceError: LocalizedError {
    case noConsent, noConditioning, noModel, empty, unreadable(String)
    var errorDescription: String? {
        switch self {
        case .noConsent: "This actor has not granted (or has revoked) voice consent. Cloning is disabled."
        case .noConditioning: "Build the actor's voice profile first (record or import a natural speech sample)."
        case .noModel: "Install MOSS-TTS-Nano in Model Center to enable on-device voice cloning."
        case .empty: "No speech was detected in the sample."
        case .unreadable(let s): "Could not read audio: \(s)"
        }
    }
}

struct SynthesisResult { var url: URL; var duration: Double; var engine: VoiceEngineKind; var seconds: Double }

actor VoiceEngine {
    static let shared = VoiceEngine()
    private var moss: MossTTSNanoModel?
    private var referenceCache: [UUID: MossTTSNanoReference] = [:]
    static let conditioningRate = 48000

    func unload() { moss = nil; referenceCache = [:] }

    private func loadMoss(_ dir: URL) throws -> MossTTSNanoModel {
        if let m = moss { return m }
        // CPU+GPU leaves the ANE free; MOSS's FP32 local decoder is validated on CPU/GPU upstream.
        let m = try MossTTSNanoModel(modelDirectory: dir, computeUnits: .cpuAndGPU)
        moss = m
        return m
    }

    /// Load any audio/video file (WAV, M4A, MP3, MOV, MP4) as mono floats at `rate`.
    static func loadMono(_ url: URL, rate: Int) async throws -> [Float] {
        let ext = url.pathExtension.lowercased()
        var source = url
        if ["mov", "mp4", "m4v"].contains(ext) {
            // Extract the audio track from authorized video footage locally.
            let asset = AVURLAsset(url: url)
            let out = AppPaths.temp.appendingPathComponent(UUID().uuidString + ".m4a")
            guard let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw VoiceError.unreadable(url.lastPathComponent) }
            try await s.export(to: out, as: .m4a)
            source = out
        }
        do { return try AudioFileLoader.load(url: source, targetSampleRate: rate) }
        catch { throw VoiceError.unreadable(error.localizedDescription) }
    }

    /// Combine samples → remove silence → noise gate → normalise → ≤ 18 s conditioning clip,
    /// then encode MOSS reference codes (the extracted voice-conditioning data).
    func buildProfile(actor: ActorProfile, modelDir: URL?) async throws -> (ActorProfile, AudioQualityReport) {
        guard actor.consent.allowsVoice else { throw VoiceError.noConsent }
        var a = actor
        let folder = AppPaths.actor(a.id)
        var combined: [Float] = []
        for s in a.voice.samples {
            let x = try await VoiceEngine.loadMono(folder.appendingPathComponent(s.fileName), rate: VoiceEngine.conditioningRate)
            combined += AudioDSP.removeSilence(x, sampleRate: VoiceEngine.conditioningRate)
            combined += [Float](repeating: 0, count: VoiceEngine.conditioningRate / 5)
        }
        guard !combined.isEmpty else { throw VoiceError.empty }
        var clean = AudioDSP.noiseGate(combined, sampleRate: VoiceEngine.conditioningRate)
        clean = AudioDSP.normalize(clean, targetDB: -3)
        let maxLen = VoiceEngine.conditioningRate * 18
        if clean.count > maxLen { clean = Array(clean.prefix(maxLen)) }
        let report = AudioDSP.analyze(clean, sampleRate: VoiceEngine.conditioningRate)
        try AppPaths.write(WAV.encode(clean, sampleRate: VoiceEngine.conditioningRate), to: folder.appendingPathComponent("conditioning.wav"))
        a.voice.conditioningFile = "conditioning.wav"
        if let dir = modelDir {
            try await ResourceCoordinator.shared.acquire(.voice)
            let m = try loadMoss(dir)
            let ref = try await m.encodeReference(channels: [clean], sampleRate: VoiceEngine.conditioningRate)
            let data = try JSONEncoder().encode(ref.codes)
            try AppPaths.write(data, to: folder.appendingPathComponent("reference_codes.json"))
            a.voice.referenceCodesFile = "reference_codes.json"
            referenceCache[a.id] = ref
        }
        return (a, report)
    }

    private func reference(for a: ActorProfile, model m: MossTTSNanoModel) async throws -> MossTTSNanoReference {
        if let r = referenceCache[a.id] { return r }
        let folder = AppPaths.actor(a.id)
        if let f = a.voice.referenceCodesFile, let d = try? Data(contentsOf: folder.appendingPathComponent(f)),
           let codes = try? JSONDecoder().decode([[Int32]].self, from: d) {
            let r = try MossTTSNanoReference(codes: codes); referenceCache[a.id] = r; return r
        }
        guard let c = a.voice.conditioningFile else { throw VoiceError.noConditioning }
        let x = try await VoiceEngine.loadMono(folder.appendingPathComponent(c), rate: VoiceEngine.conditioningRate)
        let r = try await m.encodeReference(channels: [x], sampleRate: VoiceEngine.conditioningRate)
        referenceCache[a.id] = r
        return r
    }

    /// Synthesize one line. Uses cloning when the actor has consent + conditioning + the model;
    /// otherwise uses system TTS and says so in the returned engine kind.
    func speak(_ text: String, actor: ActorProfile?, controls: DeliveryControls, modelDir: URL?, to out: URL, seed: UInt64 = 1) async throws -> SynthesisResult {
        let started = Date()
        let shaped = controls.shapedText(text)
        var samples: [Float]
        var rate: Int
        var engine: VoiceEngineKind
        if let a = actor, a.voice.preferredEngine == .mossClone, a.consent.allowsVoice, a.voice.hasCloneConditioning, let dir = modelDir {
            try await ResourceCoordinator.shared.acquire(.voice)
            let m = try loadMoss(dir)
            let ref = try await reference(for: a, model: m)
            let frames = min(600, max(40, Int(Double(shaped.count) * 1.4) + 40))
            let result = try await m.synthesize(text: shaped, reference: ref, options: MossTTSNanoOptions(maxFrames: frames, seed: seed))
            samples = result.mono; rate = 48000; engine = .mossClone
        } else {
            if let a = actor, a.voice.preferredEngine == .mossClone, a.voice.hasCloneConditioning, !a.consent.allowsVoice { throw VoiceError.noConsent }
            let rendered = try await SystemSpeech.render(shaped, voiceIdentifier: actor?.voice.systemVoiceIdentifier, rate: controls.speed)
            samples = rendered.0; rate = rendered.1
            engine = .systemTTS
        }
        let pitchRate = pow(2, controls.pitch / 12)
        samples = AudioDSP.applyDelivery(samples, sampleRate: rate, volume: controls.volume, rate: engine == .mossClone ? controls.speed * pitchRate : pitchRate,
                                         whisper: controls.whisper, shout: controls.shout)
        samples = AudioDSP.normalizeRMS(samples, targetDB: controls.whisper ? -26 : (controls.shout ? -14 : -20))
        let pre = [Float](repeating: 0, count: Int(controls.pauseBefore * Double(rate)))
        let post = [Float](repeating: 0, count: Int(controls.pauseAfter * Double(rate)))
        samples = pre + samples + post
        try AppPaths.write(WAV.encode(samples, sampleRate: rate), to: out)
        return SynthesisResult(url: out, duration: Double(samples.count) / Double(rate), engine: engine, seconds: Date().timeIntervalSince(started))
    }
}

/// AVSpeechSynthesizer rendered offline to a buffer (standard TTS — not cloning).
enum SystemSpeech {
    static func render(_ text: String, voiceIdentifier: String?, rate: Double) async throws -> ([Float], Int) {
        let synth = AVSpeechSynthesizer()
        let u = AVSpeechUtterance(string: text)
        u.voice = voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? AVSpeechSynthesisVoice(language: "en-US")
        u.rate = Float(Double(AVSpeechUtteranceDefaultSpeechRate) * rate)
        return try await withCheckedThrowingContinuation { cont in
            var samples: [Float] = []
            var sampleRate = 22050
            var finished = false
            synth.write(u) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    if !finished { finished = true; cont.resume(returning: (samples, sampleRate)) }
                    return
                }
                sampleRate = Int(pcm.format.sampleRate)
                if let f = pcm.floatChannelData { samples += UnsafeBufferPointer(start: f[0], count: Int(pcm.frameLength)) }
                else if let i = pcm.int16ChannelData { samples += UnsafeBufferPointer(start: i[0], count: Int(pcm.frameLength)).map { Float($0) / 32768 } }
            }
            // Keep the synthesizer alive until the callback finishes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { if !finished { finished = true; _ = synth; cont.resume(throwing: VoiceError.empty) } }
        }
    }

    static var voices: [AVSpeechSynthesisVoice] { AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") } }
}

/// In-app recording of natural speech (no mandatory script).
@MainActor
final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording = false
    @Published var level: Float = 0
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private(set) var url: URL?

    func start(to url: URL) throws {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetooth])
        try s.setActive(true)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder?.isMeteringEnabled = true
        recorder?.record()
        self.url = url
        isRecording = true
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let r = self.recorder else { return }
                r.updateMeters(); self.level = max(0, (r.averagePower(forChannel: 0) + 60) / 60)
            }
        }
    }

    func stop() -> URL? {
        recorder?.stop(); timer?.invalidate(); timer = nil; isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return url
    }
}
