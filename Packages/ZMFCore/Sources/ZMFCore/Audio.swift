// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Audio DSP on plain Float buffers: voice-sample quality checks (silence, noise floor,
// clipping), silence removal, normalisation, a spectral-gate-free noise gate, WAV I/O,
// procedural score + ambience + foley synthesis (spec §20, all original/authored here), and
// amplitude/text driven viseme timing for procedural lip-sync (spec §18).

import Foundation

public struct AudioQualityReport: Codable, Hashable, Sendable {
    public var durationSeconds: Double
    public var speechSeconds: Double
    public var peak: Double
    public var rmsDBFS: Double
    public var noiseFloorDBFS: Double
    public var snrDB: Double
    public var clippedRatio: Double
    public var issues: [String]
    public var usableForCloning: Bool
}

public enum AudioDSP {
    public static func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        var s: Float = 0
        for v in x { s += v * v }
        return (s / Float(x.count)).squareRoot()
    }
    public static func dB(_ v: Float) -> Double { 20 * log10(Double(max(v, 1e-9))) }

    /// Frame energies over 20 ms windows.
    public static func frameRMS(_ x: [Float], sampleRate: Int, window: Double = 0.02) -> [Float] {
        let n = max(1, Int(Double(sampleRate) * window))
        return stride(from: 0, to: x.count, by: n).map { rms(x[$0..<min($0 + n, x.count)]) }
    }

    public static func analyze(_ x: [Float], sampleRate: Int) -> AudioQualityReport {
        let dur = Double(x.count) / Double(max(sampleRate, 1))
        let frames = frameRMS(x, sampleRate: sampleRate)
        let sorted = frames.sorted()
        let noise = sorted.isEmpty ? 0 : sorted[Int(Double(sorted.count) * 0.1)]
        let speechThresh = max(noise * 3.2, 0.006)
        let speechFrames = frames.filter { $0 > speechThresh }
        let speechLevel = speechFrames.isEmpty ? 0 : speechFrames.reduce(0, +) / Float(speechFrames.count)
        let peak = x.reduce(Float(0)) { max($0, abs($1)) }
        let clipped = x.isEmpty ? 0 : Double(x.filter { abs($0) >= 0.99 }.count) / Double(x.count)
        let snr = dB(speechLevel) - dB(noise)
        var issues: [String] = []
        let speechSecs = Double(speechFrames.count) * 0.02
        if speechSecs < 3 { issues.append("Less than 3 s of speech detected — record a longer natural sample (10–25 s works best).") }
        if clipped > 0.001 { issues.append(String(format: "Clipping detected (%.2f%% of samples) — move further from the mic.", clipped * 100)) }
        if snr < 15 { issues.append(String(format: "Background noise is high (SNR %.0f dB) — find a quieter room.", snr)) }
        if dB(peak) < -24 { issues.append("Recording is very quiet — speak closer to the microphone.") }
        if dur > 20 { issues.append("Long sample: the cloning model uses up to ~20 s of reference; extra audio is trimmed.") }
        return AudioQualityReport(durationSeconds: dur, speechSeconds: speechSecs, peak: Double(peak), rmsDBFS: dB(rms(x[...])),
                                  noiseFloorDBFS: dB(noise), snrDB: snr, clippedRatio: clipped, issues: issues,
                                  usableForCloning: speechSecs >= 3 && clipped < 0.01 && snr >= 10)
    }

    /// Remove leading/trailing silence and shorten internal pauses longer than `maxPause`.
    public static func removeSilence(_ x: [Float], sampleRate: Int, maxPause: Double = 0.35) -> [Float] {
        let win = max(1, sampleRate / 50)
        let frames = frameRMS(x, sampleRate: sampleRate)
        let sortedFrames = frames.sorted()
        let noise: Float = sortedFrames.isEmpty ? 0 : sortedFrames[Int(Double(sortedFrames.count) * 0.1)]
        let thresh = max(noise * 2.5, 0.004)
        var out: [Float] = []
        out.reserveCapacity(x.count)
        var silentRun = 0
        let maxSilentFrames = Int(maxPause / 0.02)
        guard let first = frames.firstIndex(where: { $0 > thresh }), let last = frames.lastIndex(where: { $0 > thresh }) else { return [] }
        for f in first...last {
            let lo = f * win, hi = min(lo + win, x.count)
            if frames[f] <= thresh { silentRun += 1; if silentRun > maxSilentFrames { continue } } else { silentRun = 0 }
            out += x[lo..<hi]
        }
        return out
    }

    /// Peak-normalise to `targetDB` dBFS (default −1 dB).
    public static func normalize(_ x: [Float], targetDB: Double = -1) -> [Float] {
        let peak = x.reduce(Float(0)) { max($0, abs($1)) }
        guard peak > 1e-6 else { return x }
        let g = Float(pow(10, targetDB / 20)) / peak
        return x.map { $0 * g }
    }

    /// Loudness-normalise to a target RMS (dialogue leveling), with a hard ceiling.
    public static func normalizeRMS(_ x: [Float], targetDB: Double = -20) -> [Float] {
        let r = rms(x[...])
        guard r > 1e-6 else { return x }
        let g = Float(pow(10, targetDB / 20)) / r
        return x.map { max(-0.98, min(0.98, $0 * g)) }
    }

    /// Downward expander/noise gate with smoothing — basic local noise reduction.
    public static func noiseGate(_ x: [Float], sampleRate: Int, reductionDB: Double = 18) -> [Float] {
        let frames = frameRMS(x, sampleRate: sampleRate)
        guard !frames.isEmpty else { return x }
        let noise = frames.sorted()[Int(Double(frames.count) * 0.1)]
        let thresh = noise * 2
        let floorGain = Float(pow(10, -reductionDB / 20))
        let win = max(1, sampleRate / 50)
        var out = x
        var g: Float = 1
        for (f, e) in frames.enumerated() {
            let target: Float = e > thresh ? 1 : floorGain
            for i in (f * win)..<min((f + 1) * win, x.count) {
                g += (target - g) * (target > g ? 0.01 : 0.0015)
                out[i] = x[i] * g
            }
        }
        return out
    }

    public static func resampleLinear(_ x: [Float], from: Int, to: Int) -> [Float] {
        guard from != to, !x.isEmpty else { return x }
        let ratio = Double(from) / Double(to)
        let n = Int(Double(x.count) / ratio)
        return (0..<n).map { i in
            let p = Double(i) * ratio
            let a = Int(p), b = min(a + 1, x.count - 1)
            let f = Float(p - Double(a))
            return x[a] * (1 - f) + x[b] * f
        }
    }

    /// Prosody controls applied to synthesized dialogue (speed via resampling-free time stretch
    /// is not attempted; speed/pitch are applied together by resampling, volume by gain,
    /// whisper by high-pass + noise blend, shout by soft saturation). Always labelled in UI.
    public static func applyDelivery(_ x: [Float], sampleRate: Int, volume: Double, rate: Double, whisper: Bool, shout: Bool) -> [Float] {
        var y = x
        if abs(rate - 1) > 0.01 { y = resampleLinear(y, from: Int(Double(sampleRate) * rate), to: sampleRate) }
        if whisper {
            var prev: Float = 0
            var seed: UInt32 = 1234
            y = y.map { v -> Float in
                let hp = v - prev; prev = v
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let n = (Float(seed >> 8) / Float(1 << 24) - 0.5) * abs(v) * 0.8
                return hp * 0.6 + n
            }
        }
        if shout { y = y.map { tanh($0 * 2.2) * 0.9 } }
        return y.map { $0 * Float(volume) }
    }

    public static func mix(_ tracks: [(samples: [Float], offset: Int, gain: Float)], length: Int? = nil) -> [Float] {
        let n = length ?? tracks.map { $0.offset + $0.samples.count }.max() ?? 0
        var out = [Float](repeating: 0, count: n)
        for t in tracks { for (i, v) in t.samples.enumerated() where t.offset + i < n && t.offset + i >= 0 { out[t.offset + i] += v * t.gain } }
        // Soft limiter above 0.9.
        return out.map { v -> Float in
            let a = abs(v)
            guard a > 0.9 else { return v }
            let limited: Float = 0.9 + 0.1 * tanh((a - 0.9) * 10)
            return v > 0 ? limited : -limited
        }
    }
}

// MARK: - WAV I/O

public enum WAV {
    /// 16-bit PCM WAV, mono or interleaved stereo.
    public static func encode(_ samples: [Float], sampleRate: Int, channels: Int = 1) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let dataBytes = UInt32(samples.count * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataBytes); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(UInt16(channels)); u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * channels * 2)); u16(UInt16(channels * 2)); u16(16)
        d.append("data".data(using: .ascii)!); u32(dataBytes)
        var pcm = [Int16](repeating: 0, count: samples.count)
        for (i, v) in samples.enumerated() { pcm[i] = Int16(max(-1, min(1, v)) * 32767).littleEndian }
        pcm.withUnsafeBytes { raw in d.append(contentsOf: Array(raw)) }
        return d
    }

    /// Decode 16-bit PCM or 32-bit float WAV to mono floats.
    public static func decode(_ d: Data) -> (samples: [Float], sampleRate: Int)? {
        let b = [UInt8](d)
        guard b.count > 44, String(bytes: b[0..<4], encoding: .ascii) == "RIFF" else { return nil }
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        var p = 12
        var fmt = 1, ch = 1, rate = 44100, bits = 16
        while p + 8 <= b.count {
            let id = String(bytes: b[p..<p + 4], encoding: .ascii) ?? ""
            let size = u32(p + 4)
            if id == "fmt " { fmt = u16(p + 8); ch = u16(p + 10); rate = u32(p + 12); bits = u16(p + 22) }
            if id == "data" {
                let start = p + 8, end = min(b.count, start + size)
                var out: [Float] = []
                if fmt == 1 && bits == 16 {
                    let frames = (end - start) / (2 * ch)
                    out.reserveCapacity(frames)
                    for f in 0..<frames {
                        var s: Float = 0
                        for c in 0..<ch { let o = start + (f * ch + c) * 2; s += Float(Int16(bitPattern: UInt16(b[o]) | UInt16(b[o + 1]) << 8)) / 32768 }
                        out.append(s / Float(ch))
                    }
                } else if fmt == 3 && bits == 32 {
                    let frames = (end - start) / (4 * ch)
                    for f in 0..<frames {
                        var s: Float = 0
                        for c in 0..<ch { let o = start + (f * ch + c) * 4; s += Float(bitPattern: UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24) }
                        out.append(s / Float(ch))
                    }
                } else { return nil }
                return (out, rate)
            }
            p += 8 + size + (size & 1)
        }
        return nil
    }
}

// MARK: - Procedural score, ambience and foley (spec §20)

public enum ScoreMood: String, Codable, CaseIterable, Sendable, Identifiable {
    case suspense = "Suspense", romance = "Romance", action = "Action", comedy = "Comedy", fantasy = "Fantasy",
         horror = "Horror", holiday = "Holiday", emotional = "Emotional"
    public var id: String { rawValue }
    var bpm: Double { switch self { case .action: 132; case .comedy: 118; case .holiday: 104; case .suspense: 84; case .horror: 60; case .romance: 72; case .fantasy: 90; case .emotional: 66 } }
    /// Root MIDI note and chord progression (scale degrees as semitone offsets of triads).
    var progression: [[Int]] {
        switch self {
        case .suspense: [[0, 3, 7], [1, 4, 8], [0, 3, 7], [-1, 3, 6]]
        case .romance: [[0, 4, 7, 11], [9, 12, 16], [5, 9, 12, 16], [7, 11, 14]]
        case .action: [[0, 3, 7], [8, 12, 15], [3, 7, 10], [10, 14, 17]]
        case .comedy: [[0, 4, 7], [5, 9, 12], [7, 11, 14], [0, 4, 7]]
        case .fantasy: [[0, 4, 7], [2, 6, 9], [4, 7, 11], [5, 9, 12]]
        case .horror: [[0, 3, 6], [1, 4, 7], [0, 3, 6], [6, 9, 12]]
        case .holiday: [[0, 4, 7], [9, 12, 16], [5, 9, 12], [7, 11, 14, 17]]
        case .emotional: [[9, 12, 16], [5, 9, 12], [0, 4, 7], [7, 11, 14]]
        }
    }
    var root: Int { switch self { case .horror, .suspense: 45; case .action: 40; default: 48 } }
    var percussion: Bool { [.action, .comedy, .holiday, .suspense].contains(self) }
    var bells: Bool { [.holiday, .fantasy].contains(self) }
}

public enum ProceduralAudio {
    static func freq(_ midi: Int) -> Double { 440 * pow(2, Double(midi - 69) / 12) }

    struct RNG { var s: UInt64; mutating func next() -> Float { s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(s >> 40) / Float(1 << 24) * 2 - 1 } }

    /// Original procedural soundtrack: pads + bass + optional pulse/percussion/bells.
    public static func score(mood: ScoreMood, seconds: Double, sampleRate: Int = 44100, seed: UInt64 = 7) -> [Float] {
        let n = Int(seconds * Double(sampleRate))
        var out = [Float](repeating: 0, count: n)
        var rng = RNG(s: seed)
        let beat = 60.0 / mood.bpm
        let bar = beat * 4
        let sr = Double(sampleRate)
        let tau = 2 * Double.pi
        for i in 0..<n {
            let t = Double(i) / sr
            let barIndex = Int(t / bar)
            let chord = mood.progression[barIndex % mood.progression.count]
            let tb = t.truncatingRemainder(dividingBy: bar)
            // Pad: detuned saws softened; slow attack per bar.
            let env: Double = min(1, tb / 0.8) * (0.85 + 0.15 * sin(tau * t * 0.2))
            var v = 0.0
            for (k, deg) in chord.enumerated() {
                let f = freq(mood.root + 12 + deg)
                let p1: Double = sin(tau * f * t) * 0.5
                let p2: Double = sin(tau * f * 1.003 * t + Double(k)) * 0.3
                let p3: Double = sin(tau * f * 2 * t) * 0.08
                v += p1 + p2 + p3
            }
            v *= 0.06 * env
            // Bass on beats.
            let tbeat = t.truncatingRemainder(dividingBy: beat)
            let bassF = freq(mood.root + chord[0])
            let bass: Double = sin(tau * bassF * t) * exp(-tbeat * 3) * 0.16
            v += bass
            if mood.percussion {
                let beatN = Int(t / beat) % 4
                if beatN == 0 || beatN == 2 {   // kick
                    let kf: Double = 55 + 80 * exp(-tbeat * 30)
                    let kick: Double = sin(tau * kf * tbeat) * exp(-tbeat * 12) * 0.35
                    v += kick
                }
                if beatN == 1 || beatN == 3 { let sn: Double = Double(rng.next()) * exp(-tbeat * 22) * 0.12; v += sn }   // snare-ish
                let half: Double = (t / (beat / 2)).truncatingRemainder(dividingBy: 1) * beat / 2
                let hat: Double = Double(rng.next()) * exp(-half * 80) * 0.03
                v += hat
            }
            if mood.bells {
                let eighth = beat / 2
                let te = t.truncatingRemainder(dividingBy: eighth)
                let step = Int(t / eighth)
                if step % 3 == 0 {
                    let note = mood.root + 24 + chord[step % chord.count]
                    let nf = freq(note)
                    let b1: Double = sin(tau * nf * te) * exp(-te * 6) * 0.07
                    let b2: Double = sin(tau * nf * 2.76 * te) * exp(-te * 9) * 0.02
                    v += b1 + b2
                }
            }
            if mood == .horror || mood == .suspense {
                let drone: Double = sin(tau * 31 * t) * 0.05 * (0.5 + 0.5 * sin(tau * t * 0.07))
                v += drone
            }
            out[i] = Float(v)
        }
        // Fade in/out.
        let fade = min(n / 4, sampleRate * 2)
        for i in 0..<fade { let g = Float(i) / Float(max(fade, 1)); out[i] *= g; out[n - 1 - i] *= g }
        return AudioDSP.normalize(out, targetDB: -6)
    }

    public enum Ambience: String, CaseIterable, Codable, Sendable { case roomTone = "Room tone", rain = "Rain", wind = "Wind", city = "City street", forest = "Forest", ocean = "Ocean", fireplace = "Fireplace" }

    public static func ambience(_ kind: Ambience, seconds: Double, sampleRate: Int = 44100, seed: UInt64 = 3) -> [Float] {
        let n = Int(seconds * Double(sampleRate))
        var rng = RNG(s: seed)
        var out = [Float](repeating: 0, count: n)
        var lp: Float = 0, lp2: Float = 0, b0: Float = 0
        let tau = 2 * Float.pi
        for i in 0..<n {
            let w = rng.next()
            let t = Float(i) / Float(sampleRate)
            var v: Float
            switch kind {
            case .roomTone: lp += (w - lp) * 0.02; v = lp * 0.4
            case .rain: lp += (w - lp) * 0.5; v = (w - lp) * 0.25 + (rng.next() > 0.9985 ? rng.next() * 0.5 : 0)
            case .wind:
                let mod: Float = 0.5 + 0.5 * sin(t * 0.35) * sin(t * 0.13)
                lp += (w - lp) * (0.01 + 0.03 * mod); v = lp * 1.6 * mod
            case .city:
                lp += (w - lp) * 0.05; lp2 += (lp - lp2) * 0.05
                let hum: Float = sin(tau * 110 * t) * 0.01
                v = lp2 * 1.2 + hum
            case .forest:
                lp += (w - lp) * 0.03
                let bird: Float = sin(t * 37) > 0.995 ? sin(tau * 3200 * t) * 0.08 : 0
                v = lp * 0.4 + bird
            case .ocean:
                let swell: Float = 0.5 + 0.5 * sin(tau * t / 7)
                lp += (w - lp) * (0.02 + 0.2 * swell); v = lp * swell * 0.9
            case .fireplace: lp += (w - lp) * 0.08; b0 = rng.next() > 0.9993 ? 1 : b0 * 0.97; v = lp * 0.25 + b0 * rng.next() * 0.5
            }
            out[i] = v
        }
        return AudioDSP.normalizeRMS(out, targetDB: -32)
    }

    public enum Foley: String, CaseIterable, Codable, Sendable { case footsteps = "Footsteps", doorKnock = "Door knock", doorClose = "Door close", impact = "Impact", whoosh = "Whoosh", glass = "Glass clink", heartbeat = "Heartbeat", thunder = "Thunder" }

    public static func foley(_ kind: Foley, seconds: Double = 2, sampleRate: Int = 44100, seed: UInt64 = 11) -> [Float] {
        let n = Int(seconds * Double(sampleRate))
        var rng = RNG(s: seed)
        var out = [Float](repeating: 0, count: n)
        let sr = Float(sampleRate)
        let tau = 2 * Float.pi
        func hit(at t0: Float, freq: Float, decay: Float, noise: Float, gain: Float) {
            let s = Int(t0 * sr)
            var lp: Float = 0
            for i in s..<min(n, s + Int(sr * 0.6)) {
                let t = Float(i - s) / sr
                lp += (rng.next() - lp) * 0.3
                let tone: Float = sin(tau * freq * t) * (1 - noise)
                out[i] += (tone + lp * noise) * exp(-t * decay) * gain
            }
        }
        switch kind {
        case .footsteps: var t: Float = 0.05; while t < Float(seconds) - 0.2 { hit(at: t, freq: 90, decay: 40, noise: 0.7, gain: 0.8); t += 0.52 }
        case .doorKnock: for k in 0..<3 { hit(at: 0.1 + Float(k) * 0.18, freq: 180, decay: 35, noise: 0.3, gain: 0.9) }
        case .doorClose: hit(at: 0.05, freq: 70, decay: 9, noise: 0.5, gain: 1); hit(at: 0.12, freq: 1400, decay: 60, noise: 0.6, gain: 0.3)
        case .impact: hit(at: 0.02, freq: 50, decay: 6, noise: 0.6, gain: 1.2)
        case .whoosh:
            var lp: Float = 0
            for i in 0..<n {
                let t = Float(i) / sr
                let env: Float = sin(min(1, t / Float(seconds)) * Float.pi)
                lp += (rng.next() - lp) * (0.02 + 0.2 * env); out[i] = lp * env * 1.5
            }
        case .glass: hit(at: 0.05, freq: 2900, decay: 7, noise: 0.05, gain: 0.5); hit(at: 0.05, freq: 4100, decay: 9, noise: 0, gain: 0.25)
        case .heartbeat: var t: Float = 0.05; while t < Float(seconds) - 0.4 { hit(at: t, freq: 45, decay: 18, noise: 0.1, gain: 1); hit(at: t + 0.22, freq: 40, decay: 22, noise: 0.1, gain: 0.7); t += 0.85 }
        case .thunder:
            var lp: Float = 0
            for i in 0..<n {
                let t = Float(i) / sr
                lp += (rng.next() - lp) * 0.015
                let attack: Float = t < 0.08 ? t / 0.08 : 1
                out[i] = lp * 3 * exp(-t * 0.9) * attack
            }
        }
        return AudioDSP.normalize(out, targetDB: -3)
    }
}

// MARK: - Lip-sync (procedural, labelled — spec §18)

public enum Viseme: Int, Codable, Sendable, CaseIterable {
    case rest = 0, mbp, fv, th, ee, ah, oh, oo, ch, l
    /// Mouth opening (0…1) and width (0…1) used by the procedural face renderer.
    public var shape: (open: Double, width: Double) {
        switch self {
        case .rest: (0.02, 0.5); case .mbp: (0, 0.45); case .fv: (0.12, 0.55); case .th: (0.18, 0.55); case .ee: (0.3, 0.85)
        case .ah: (0.85, 0.65); case .oh: (0.6, 0.4); case .oo: (0.35, 0.25); case .ch: (0.25, 0.5); case .l: (0.4, 0.6)
        }
    }
}

public struct VisemeFrame: Codable, Hashable, Sendable {
    public var time: Double; public var viseme: Viseme; public var open: Double
    public init(time: Double, viseme: Viseme, open: Double) { self.time = time; self.viseme = viseme; self.open = open }
}

public enum LipSync {
    /// Grapheme → viseme approximation (English). Used for phoneme timing distribution.
    public static func visemes(for text: String) -> [Viseme] {
        var out: [Viseme] = []
        let s = Array(text.lowercased())
        var i = 0
        while i < s.count {
            let c = s[i]
            let next: Character? = i + 1 < s.count ? s[i + 1] : nil
            switch c {
            case "m", "b", "p": out.append(.mbp)
            case "f", "v": out.append(.fv)
            case "t" where next == "h": out.append(.th); i += 1
            case "c" where next == "h", "s" where next == "h": out.append(.ch); i += 1
            case "j", "s", "z", "c", "x": out.append(.ch)
            case "e", "i", "y": out.append(.ee)
            case "a": out.append(.ah)
            case "o" where next == "o": out.append(.oo); i += 1
            case "o": out.append(.oh)
            case "u", "w", "q": out.append(.oo)
            case "l", "n", "d", "t", "r", "k", "g", "h": out.append(.l)
            case " ", ",", ".", "!", "?", ";", ":", "—", "-": if out.last != .rest { out.append(.rest) }
            default: break
            }
            i += 1
        }
        return out
    }

    /// Combine text visemes with the audio amplitude envelope: viseme order from text, timing
    /// and opening from measured energy (24 fps frames).
    public static func track(text: String, samples: [Float], sampleRate: Int, fps: Double = 24) -> [VisemeFrame] {
        let vis = visemes(for: text).filter { $0 != .rest }
        // Frame windows are placed by time (not by a rounded hop) so N seconds → N·fps frames.
        let frameCount = Int((Double(samples.count) * fps / Double(max(sampleRate, 1))).rounded(.up))
        let env: [Float] = (0..<frameCount).map { i in
            let a = Int(Double(i) * Double(sampleRate) / fps)
            let b = min(samples.count, Int(Double(i + 1) * Double(sampleRate) / fps))
            return a < b ? AudioDSP.rms(samples[a..<b]) : 0
        }
        guard let maxE = env.max(), maxE > 0 else { return [] }
        let voiced = env.map { $0 / maxE > 0.12 }
        let voicedCount = max(1, voiced.filter { $0 }.count)
        var k = 0
        var frames: [VisemeFrame] = []
        for (i, e) in env.enumerated() {
            let t = Double(i) / fps
            if voiced[i], !vis.isEmpty {
                let idx = min(vis.count - 1, k * vis.count / voicedCount)
                let v = vis[idx]
                frames.append(VisemeFrame(time: t, viseme: v, open: min(1, v.shape.open * Double(0.5 + e / maxE))))
                k += 1
            } else {
                frames.append(VisemeFrame(time: t, viseme: .rest, open: 0.02))
            }
        }
        return frames
    }

    /// Natural blink times (every 2–6 s).
    public static func blinks(duration: Double, seed: UInt64 = 5) -> [Double] {
        var rng = ProceduralAudio.RNG(s: seed)
        var t = 1.2
        var out: [Double] = []
        while t < duration { out.append(t); t += 2.5 + Double(rng.next() + 1) * 1.8 }
        return out
    }
}
