import Foundation
import AVFoundation

/// ZMF Voice Lab engine. Uses Apple's on-device speech synthesis. This is NOT voice cloning and is labeled as such.
@MainActor
final class VoiceEngine: NSObject, ObservableObject {
    static let shared = VoiceEngine()

    @Published var personalVoiceStatus: String = "Not requested"
    @Published var isRecording = false
    @Published var lastError: String?

    private let previewSynth = AVSpeechSynthesizer()
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var player: AVAudioPlayer?

    static var englishVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    static var personalVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.voiceTraits.contains(.isPersonalVoice) }
    }

    static func describe(_ v: AVSpeechSynthesisVoice) -> String {
        let q: String
        switch v.quality {
        case .premium: q = "Premium"
        case .enhanced: q = "Enhanced"
        default: q = "Default"
        }
        let personal = v.voiceTraits.contains(.isPersonalVoice) ? " · Personal Voice" : ""
        return "\(v.name) (\(v.language), \(q))\(personal)"
    }

    func requestPersonalVoice() {
        AVSpeechSynthesizer.requestPersonalVoiceAuthorization { status in
            let text: String
            switch status {
            case .authorized: text = "Authorized"
            case .denied: text = "Denied in Settings"
            case .unsupported: text = "Unsupported on this device"
            case .notDetermined: text = "Not determined"
            @unknown default: text = "Unknown"
            }
            Task { @MainActor in VoiceEngine.shared.personalVoiceStatus = text }
        }
    }

    func utterance(_ text: String, voice: VoiceDNA) -> AVSpeechUtterance {
        var spoken = text
        for (word, say) in voice.pronunciations { spoken = spoken.replacingOccurrences(of: word, with: say) }
        let u = AVSpeechUtterance(string: spoken)
        if let id = voice.voiceIdentifier, let v = AVSpeechSynthesisVoice(identifier: id) { u.voice = v }
        else { u.voice = AVSpeechSynthesisVoice(language: "en-US") }
        u.rate = voice.rate
        u.pitchMultiplier = voice.pitch
        return u
    }

    func preview(_ text: String, voice: VoiceDNA) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        previewSynth.stopSpeaking(at: .immediate)
        previewSynth.speak(utterance(text, voice: voice))
    }

    /// Speaks a line after whatever is already being spoken (used for live SMP chat).
    func speakQueued(_ text: String, voice: VoiceDNA) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        previewSynth.speak(utterance(text, voice: voice))
    }

    func stopSpeaking() { previewSynth.stopSpeaking(at: .immediate) }

    func play(_ url: URL) {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    // MARK: Recording authorized samples

    func startRecording() async -> Bool {
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { lastError = "Microphone permission denied."; return false }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            let url = AppPaths.audio.appendingPathComponent(UUID().uuidString + ".m4a")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                                           AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue]
            recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder?.record()
            recordingURL = url
            isRecording = true
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func stopRecording() -> (String, Double)? {
        guard let r = recorder, let url = recordingURL else { return nil }
        let d = r.currentTime
        r.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return (url.lastPathComponent, d)
    }
}

/// Renders an utterance to an audio file entirely on-device (AVSpeechSynthesizer.write).
final class SpeechFileRenderer: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var file: AVAudioFile?
    private var continuation: CheckedContinuation<Double, Error>?
    private let once = OnceFlag()
    private var url: URL
    private var frames: AVAudioFramePosition = 0
    private var sampleRate: Double = 22050

    init(url: URL) {
        self.url = url
        super.init()
        synth.delegate = self
    }

    private func finish(_ result: Result<Double, Error>) {
        guard once.claim() else { return }
        file = nil  // closes the file
        continuation?.resume(with: result)
        continuation = nil
    }

    /// Returns rendered duration in seconds.
    func render(_ utterance: AVSpeechUtterance) async throws -> Double {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Double, Error>) in
            self.continuation = cont
            synth.write(utterance) { [weak self] buffer in
                guard let self else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    self.finish(.success(Double(self.frames) / self.sampleRate))
                    return
                }
                do {
                    if self.file == nil {
                        self.sampleRate = pcm.format.sampleRate
                        self.file = try AVAudioFile(forWriting: self.url, settings: pcm.format.settings,
                                                    commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try self.file?.write(from: pcm)
                    self.frames += AVAudioFramePosition(pcm.frameLength)
                } catch {
                    self.finish(.failure(error))
                }
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(.success(Double(frames) / sampleRate))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(.failure(AnalysisError.cancelled))
    }

    @MainActor
    static func renderLine(_ text: String, voice: VoiceDNA) async throws -> (String, Double) {
        let name = UUID().uuidString + ".caf"
        let url = AppPaths.audio.appendingPathComponent(name)
        let renderer = SpeechFileRenderer(url: url)
        let u = VoiceEngine.shared.utterance(text, voice: voice)
        let d = try await renderer.render(u)
        return (name, d)
    }
}
