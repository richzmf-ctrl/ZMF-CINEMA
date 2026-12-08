// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// GREENLIGHT PRODUCTION state machine (spec §21), editing timeline with undo/redo (§19),
// render jobs + checkpointing (§22), resource governor (§22), export options (§19) and the
// ZMF Omniverse canon model (§25).

import Foundation

// MARK: - Greenlight pipeline

public enum PipelineStep: Int, Codable, CaseIterable, Sendable, Identifiable {
    case analyzeStory = 1, productionBible, writeScreenplay, extractCharacters, identifyUncast, applyCasting,
         lookReferences, storyboards, shotLists, dialogue, renderShots, continuity, assembleScenes,
         assembleProduction, mixAudio, qualityCheck, exportFinalCut
    public var id: Int { rawValue }
    public var title: String {
        switch self {
        case .analyzeStory: "Analyze the story"
        case .productionBible: "Generate the production bible"
        case .writeScreenplay: "Write the complete screenplay"
        case .extractCharacters: "Extract characters"
        case .identifyUncast: "Identify uncast roles"
        case .applyCasting: "Apply approved casting"
        case .lookReferences: "Generate location & costume references"
        case .storyboards: "Create storyboards"
        case .shotLists: "Create shot lists"
        case .dialogue: "Generate authorized dialogue"
        case .renderShots: "Process supported shots"
        case .continuity: "Check continuity"
        case .assembleScenes: "Assemble scenes"
        case .assembleProduction: "Assemble the production"
        case .mixAudio: "Mix audio"
        case .qualityCheck: "Perform quality checks"
        case .exportFinalCut: "Export the Final Cut"
        }
    }
    public var department: Department {
        switch self {
        case .analyzeStory, .productionBible: .adaptationDirector
        case .writeScreenplay: .screenwriter
        case .extractCharacters: .scriptSupervisor
        case .identifyUncast, .applyCasting: .castingDirector
        case .lookReferences: .productionDesigner
        case .storyboards: .storyboardArtist
        case .shotLists: .director
        case .dialogue: .voiceDirector
        case .renderShots: .animationDirector
        case .continuity: .continuitySupervisor
        case .assembleScenes, .assembleProduction: .filmEditor
        case .mixAudio: .soundDesigner
        case .qualityCheck: .qaSupervisor
        case .exportFinalCut: .executiveProducer
        }
    }
}

public enum StepStatus: String, Codable, Sendable { case pending, running, awaitingApproval, done, paused, failed, skipped }

public struct StepRecord: Codable, Hashable, Sendable {
    public var status: StepStatus = .pending
    public var message: String = ""
    public var startedAt: Date?
    public var finishedAt: Date?
    public init() {}
}

public struct PipelineState: Codable, Hashable, Sendable {
    public var steps: [Int: StepRecord] = [:]
    public var autoApprove: Bool = false
    public var log: [String] = []
    public init() {}
    public func record(_ s: PipelineStep) -> StepRecord { steps[s.rawValue] ?? StepRecord() }
    public mutating func set(_ s: PipelineStep, _ status: StepStatus, _ message: String = "") {
        var r = record(s)
        r.status = status
        if !message.isEmpty { r.message = message }
        if status == .running { r.startedAt = Date() }
        if status == .done || status == .failed || status == .skipped { r.finishedAt = Date() }
        steps[s.rawValue] = r
        log.append("[\(ISO8601DateFormatter().string(from: Date()))] \(s.title): \(status.rawValue)\(message.isEmpty ? "" : " — " + message)")
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
    /// The next step to execute (first not done/skipped).
    public var nextStep: PipelineStep? { PipelineStep.allCases.first { let st = record($0).status; return st != .done && st != .skipped } }
    public var progress: Double { Double(PipelineStep.allCases.filter { [.done, .skipped].contains(record($0).status) }.count) / Double(PipelineStep.allCases.count) }
}

// MARK: - Timeline (Mago: Shot → Track → Clip → Asset)

public enum TrackKind: String, Codable, CaseIterable, Sendable { case video = "Video", dialogue = "Dialogue", music = "Music", effects = "Sound effects", titles = "Titles", subtitles = "Subtitles", overlay = "Overlays" }

public enum TransitionKind: String, Codable, CaseIterable, Sendable { case cut = "Cut", crossDissolve = "Cross dissolve", fadeBlack = "Fade through black" }

public struct Keyframe: Codable, Hashable, Sendable { public var time: Double; public var value: Double; public init(time: Double, value: Double) { self.time = time; self.value = value } }

public struct Clip: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var assetFile: String          // relative to the production folder
    public var start: Double              // timeline position (s)
    public var inPoint: Double = 0        // source trim in
    public var duration: Double
    public var speed: Double = 1
    public var volume: Double = 1
    public var text: String? = nil        // titles / subtitles
    public var shotID: ID? = nil
    public var transition: TransitionKind = .cut
    public var crop: Double = 0           // 0…0.4 symmetric crop
    public var grade: String = "None"     // Colorist preset name
    public var opacityKeys: [Keyframe] = []
    public var volumeKeys: [Keyframe] = []
    public init(assetFile: String, start: Double, duration: Double) { self.assetFile = assetFile; self.start = start; self.duration = duration }
    public var end: Double { start + duration / max(speed, 0.01) }
}

public struct Track: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var kind: TrackKind
    public var name: String
    public var clips: [Clip] = []
    public var muted: Bool = false
    public var gain: Double = 1
    public init(kind: TrackKind, name: String) { self.kind = kind; self.name = name }
}

public struct Timeline: Codable, Hashable, Sendable {
    public var tracks: [Track] = [Track(kind: .video, name: "V1"), Track(kind: .dialogue, name: "Dialogue"),
                                  Track(kind: .music, name: "Score"), Track(kind: .effects, name: "SFX / Foley"),
                                  Track(kind: .subtitles, name: "Subtitles"), Track(kind: .titles, name: "Titles")]
    public init() {}
    public var duration: Double { tracks.flatMap(\.clips).map(\.end).max() ?? 0 }
    public func track(_ k: TrackKind) -> Track? { tracks.first { $0.kind == k } }
    public mutating func mutateTrack(_ k: TrackKind, _ f: (inout Track) -> Void) {
        if let i = tracks.firstIndex(where: { $0.kind == k }) { f(&tracks[i]) } else { var t = Track(kind: k, name: k.rawValue); f(&t); tracks.append(t) }
    }
    /// Ripple-append on a track.
    public mutating func append(_ clip: Clip, to k: TrackKind) {
        var c = clip
        mutateTrack(k) { t in c.start = t.clips.map(\.end).max() ?? 0; t.clips.append(c) }
    }
    /// Replace a shot's clip in place, keeping timing (shot replacement, §19).
    public mutating func replaceShot(_ shotID: ID, with file: String, duration: Double) {
        for ti in tracks.indices where tracks[ti].kind == .video {
            for ci in tracks[ti].clips.indices where tracks[ti].clips[ci].shotID == shotID {
                tracks[ti].clips[ci].assetFile = file
                tracks[ti].clips[ci].duration = duration
            }
        }
        ripple(.video)
    }
    public mutating func ripple(_ k: TrackKind) {
        mutateTrack(k) { t in var pos = 0.0; for i in t.clips.indices { t.clips[i].start = pos; pos = t.clips[i].end } }
    }

    public static func value(at time: Double, keys: [Keyframe], default d: Double) -> Double {
        let k = keys.sorted { $0.time < $1.time }
        guard let first = k.first else { return d }
        if time <= first.time { return first.value }
        for i in 1..<k.count where time <= k[i].time {
            let a = k[i - 1], b = k[i]
            let f = (time - a.time) / max(b.time - a.time, 1e-6)
            return a.value + (b.value - a.value) * f
        }
        return k.last!.value
    }
}

/// Snapshot-based undo/redo for the editor.
public struct UndoStack<T: Equatable> {
    public private(set) var undo: [T] = []
    public private(set) var redo: [T] = []
    public let limit: Int
    public init(limit: Int = 100) { self.limit = limit }
    public mutating func push(_ state: T) { if undo.last != state { undo.append(state) }; if undo.count > limit { undo.removeFirst() }; redo.removeAll() }
    public mutating func undo(current: T) -> T? { guard let s = undo.popLast() else { return nil }; redo.append(current); return s }
    public mutating func redo(current: T) -> T? { guard let s = redo.popLast() else { return nil }; undo.append(current); return s }
    public var canUndo: Bool { !undo.isEmpty }
    public var canRedo: Bool { !redo.isEmpty }
}

// MARK: - Render jobs (§22)

public enum RenderJobKind: String, Codable, Sendable { case storyboardFrame, lookReference, dialogue, shotClip, sceneAssembly, finalCut, liveActionComposite, voiceConditioning }
public enum RenderJobState: String, Codable, Sendable { case queued, running, paused, done, failed, cancelled }

public struct RenderJob: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var productionID: ID
    public var shotID: ID?
    public var kind: RenderJobKind
    public var title: String
    public var state: RenderJobState = .queued
    public var progress: Double = 0
    public var message: String = ""
    public var profile: RenderProfile = .standard
    public var attempts: Int = 0
    public var createdAt = Date()
    public var finishedAt: Date?
    public var elapsedSeconds: Double = 0
    public var peakMemoryMB: Double = 0
    public init(productionID: ID, shotID: ID?, kind: RenderJobKind, title: String, profile: RenderProfile) {
        self.productionID = productionID; self.shotID = shotID; self.kind = kind; self.title = title; self.profile = profile
    }
    /// Crash recovery: anything that was running when the app died is re-queued.
    public mutating func recoverAfterRestart() { if state == .running { state = .queued; message = "Resumed after interruption"; progress = 0 } }
}

public enum ThermalLevel: Int, Codable, Sendable, Comparable {
    case nominal = 0, fair, serious, critical
    public static func < (a: ThermalLevel, b: ThermalLevel) -> Bool { a.rawValue < b.rawValue }
}

public struct DeviceConditions: Sendable, Equatable {
    public var thermal: ThermalLevel
    public var lowPowerMode: Bool
    public var batteryLevel: Double?      // 0…1, nil if unknown
    public var charging: Bool
    public var availableMemoryMB: Double  // os_proc_available_memory
    public var freeStorageMB: Double
    public init(thermal: ThermalLevel, lowPowerMode: Bool, batteryLevel: Double?, charging: Bool, availableMemoryMB: Double, freeStorageMB: Double) {
        self.thermal = thermal; self.lowPowerMode = lowPowerMode; self.batteryLevel = batteryLevel; self.charging = charging
        self.availableMemoryMB = availableMemoryMB; self.freeStorageMB = freeStorageMB
    }
}

public enum GovernorDecision: Equatable, Sendable { case proceed, wait(String), refuse(String) }

/// Measured-resource scheduling (no arbitrary battery cut-offs, spec §22).
public enum ResourceGovernor {
    public static func decide(peakMemoryMB: Double, outputMB: Double, conditions c: DeviceConditions, productionMode: Bool) -> GovernorDecision {
        if c.thermal == .critical { return .wait("Device is at critical thermal state — paused until it cools.") }
        if c.thermal == .serious && !productionMode { return .wait("Device is hot (serious thermal state). Enable Production Mode while charging, or let it cool.") }
        if c.thermal == .serious && productionMode && !c.charging { return .wait("Production Mode sustains renders only while charging at serious thermal state.") }
        if c.freeStorageMB < outputMB + 500 { return .refuse("Not enough free storage (\(Int(c.freeStorageMB)) MB free).") }
        if peakMemoryMB > 0 && c.availableMemoryMB > 0 && peakMemoryMB > c.availableMemoryMB * 0.9 {
            return .wait("Needs ~\(Int(peakMemoryMB)) MB but only \(Int(c.availableMemoryMB)) MB is available to the app right now.")
        }
        if let b = c.batteryLevel, b < 0.05, !c.charging { return .wait("Battery critically low (\(Int(b * 100))%) — connect power to continue.") }
        return .proceed
    }
}

// MARK: - Export (§19)

public enum ExportResolution: String, Codable, CaseIterable, Sendable { case p720 = "720p", p1080 = "1080p", uhd = "4K"
    public var height: Int { switch self { case .p720: 720; case .p1080: 1080; case .uhd: 2160 } }
}
public enum ExportCodec: String, Codable, CaseIterable, Sendable { case h264 = "H.264", hevc = "HEVC" }
public enum ExportContainer: String, Codable, CaseIterable, Sendable { case mp4 = "MP4", mov = "MOV" }

public struct ExportSettings: Codable, Hashable, Sendable {
    public var resolution: ExportResolution = .p1080
    public var codec: ExportCodec = .hevc
    public var container: ExportContainer = .mp4
    public var aspect: AspectRatio = .widescreen
    public var fps: Int = 24
    public init() {}
    public static let supportedFPS = [24, 25, 30, 60]

    public func renderSize() -> (width: Int, height: Int) {
        let h = resolution.height
        func even(_ v: Double) -> Int { Int((v / 2).rounded()) * 2 }
        switch aspect {
        case .vertical: return (h, even(Double(h) * 16 / 9))
        case .widescreen: return (even(Double(h) * 16 / 9), h)
        case .scope: return (even(Double(h) * 16 / 9), even(Double(h) * 16 / 9 / 2.39))
        case .square: return (h, h)
        }
    }

    /// Software-side capability rules; the app additionally checks AVAssetExportSession
    /// compatibility on the device before exporting.
    public func validate() -> [String] {
        var issues: [String] = []
        if !ExportSettings.supportedFPS.contains(fps) { issues.append("Unsupported frame rate \(fps).") }
        if resolution == .uhd && fps == 60 && codec == .h264 { issues.append("4K60 H.264 is not offered; use HEVC.") }
        return issues
    }
}

// MARK: - Omniverse (§25)

public enum CanonStatus: String, Codable, CaseIterable, Sendable { case canon = "Canon", alternate = "Alternate reality", nonCanon = "Non-canon", pending = "Pending review" }

public struct UniverseEvent: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var year: Int
    public var title: String
    public var productionID: ID?
    public var characters: [String] = []
    public var facts: [String: String] = [:]    // e.g. "MAYA.status": "deceased"
    public init(year: Int, title: String) { self.year = year; self.title = title }
}

public struct Universe: Codable, Identifiable, Hashable, Sendable {
    public var id: ID = ID()
    public var name: String
    public var phases: [String] = ["Phase One"]
    public var sagas: [String] = []
    public var productions: [ID: CanonStatus] = [:]
    public var productionPhase: [ID: String] = [:]
    public var characters: [String] = []
    public var relationships: [String] = []
    public var locations: [String] = []
    public var events: [UniverseEvent] = []
    public var crossovers: [String] = []
    public init(name: String) { self.name = name }

    public struct Conflict: Hashable, Sendable { public var key: String; public var a: String; public var b: String; public var eventA: String; public var eventB: String }

    /// Flags contradictory canon facts (same key, different value, both canon) — never rewrites.
    public func conflicts() -> [Conflict] {
        var seen: [String: (String, UniverseEvent)] = [:]
        var out: [Conflict] = []
        for e in events.sorted(by: { $0.year < $1.year }) {
            if let pid = e.productionID, let st = productions[pid], st != .canon { continue }
            for (k, v) in e.facts {
                if let (pv, pe) = seen[k], pv != v {
                    // A deceased character appearing alive later is a contradiction; "status" changes forward in time are flagged only if reverting.
                    out.append(Conflict(key: k, a: pv, b: v, eventA: pe.title, eventB: e.title))
                }
                seen[k] = (v, e)
            }
        }
        return out
    }
}
