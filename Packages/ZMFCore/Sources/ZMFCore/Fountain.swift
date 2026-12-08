// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Fountain screenplay parser/formatter (https://fountain.io syntax subset): scene headings,
// INT/EXT, time of day, action, character cues, dialogue, parentheticals, transitions,
// forced scene numbers (#12#), centered text, sections (# Act) and notes. Also converts
// Final Draft FDX XML into Fountain.

import Foundation

public enum ElementKind: String, Codable, Sendable {
    case sceneHeading, action, character, dialogue, parenthetical, transition, section, centered, pageBreak, note
}

public struct ScreenplayElement: Codable, Hashable, Sendable {
    public var kind: ElementKind
    public var text: String
    public init(_ kind: ElementKind, _ text: String) { self.kind = kind; self.text = text }
}

public struct SceneHeading: Codable, Hashable, Sendable {
    public var raw: String
    public var interior: Bool
    public var exterior: Bool
    public var location: String
    public var timeOfDay: String

    public static func parse(_ line: String) -> SceneHeading {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix(".") && !s.hasPrefix("..") { s.removeFirst() }
        // strip forced scene number "#12#"
        if let r = s.range(of: #"\s*#[^#]+#\s*$"#, options: .regularExpression) { s.removeSubrange(r) }
        let upper = s.uppercased()
        var interior = false, exterior = false
        var rest = s
        let prefixes: [(String, Bool, Bool)] = [("INT./EXT.", true, true), ("INT/EXT.", true, true), ("I/E.", true, true), ("I/E ", true, true),
                                                ("EXT./INT.", true, true), ("INT.", true, false), ("INT ", true, false),
                                                ("EXT.", false, true), ("EXT ", false, true), ("EST.", false, true), ("EST ", false, true)]
        for (p, i, e) in prefixes where upper.hasPrefix(p) {
            interior = i; exterior = e; rest = String(s.dropFirst(p.count)); break
        }
        var location = rest.trimmingCharacters(in: .whitespaces)
        var tod = ""
        if let dash = location.range(of: " - ", options: .backwards) ?? location.range(of: " – ", options: .backwards) {
            tod = String(location[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
            location = String(location[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return SceneHeading(raw: s, interior: interior, exterior: exterior, location: location.uppercased(),
                            timeOfDay: tod.isEmpty ? "DAY" : tod.uppercased())
    }

    public var indicator: String { interior && exterior ? "INT./EXT." : (exterior ? "EXT." : "INT.") }
}

public struct Scene: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { number }
    public var number: Int
    public var heading: SceneHeading
    public var elements: [ScreenplayElement]
    public var act: String?

    public var dialogue: [DialogueLine] {
        var out: [DialogueLine] = []
        var speaker: String?
        var paren: String?
        for e in elements {
            switch e.kind {
            case .character: speaker = FountainParser.cleanCue(e.text); paren = nil
            case .parenthetical: paren = e.text
            case .dialogue:
                if let s = speaker {
                    out.append(DialogueLine(character: s, text: e.text, parenthetical: paren)); paren = nil
                }
            default: speaker = e.kind == .action ? nil : speaker
            }
        }
        return out
    }

    public var actionText: String { elements.filter { $0.kind == .action }.map(\.text).joined(separator: "\n") }
    public var speakingCharacters: [String] {
        var seen: [String] = []
        for l in dialogue where !seen.contains(l.character) { seen.append(l.character) }
        return seen
    }

    /// Screen-time estimate: ~1 page/minute ≈ 2.4 s per dialogue line word-group plus action reading time.
    public var estimatedSeconds: Double {
        let dialogueWords = dialogue.reduce(0) { $0 + $1.text.split(separator: " ").count }
        let actionWords = actionText.split(separator: " ").count
        return max(4, Double(dialogueWords) / 2.5 + Double(actionWords) / 4.0 + 2)
    }
}

public struct ScreenplayDocument: Codable, Hashable, Sendable {
    public var titlePage: [String: String] = [:]
    public var elements: [ScreenplayElement] = []
    public var scenes: [Scene] = []
    public init(titlePage: [String: String] = [:], elements: [ScreenplayElement] = [], scenes: [Scene] = []) {
        self.titlePage = titlePage; self.elements = elements; self.scenes = scenes
    }
    public var estimatedMinutes: Double { scenes.reduce(0) { $0 + $1.estimatedSeconds } / 60 }
}

public enum FountainParser {
    static let transitionSuffixes = ["TO:"]
    static let knownTransitions: Set<String> = ["FADE IN:", "FADE OUT.", "FADE TO BLACK.", "CUT TO BLACK.", "SMASH CUT TO:", "MATCH CUT TO:", "DISSOLVE TO:", "CUT TO:"]

    public static func isSceneHeading(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(".") && !t.hasPrefix("..") && t.count > 1 { return true }
        let u = t.uppercased()
        for p in ["INT.", "EXT.", "INT ", "EXT ", "EST.", "INT./EXT", "INT/EXT", "I/E", "EXT./INT"] where u.hasPrefix(p) { return true }
        return false
    }

    static func isCharacterCue(_ line: String) -> Bool {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("@") { return t.count > 1 }
        if t.hasSuffix("^") { t.removeLast() }
        // remove extension like (V.O.) (CONT'D)
        let base = t.replacingOccurrences(of: #"\s*\(.*\)\s*$"#, with: "", options: .regularExpression)
        guard !base.isEmpty, base.count <= 40, base.rangeOfCharacter(from: .letters) != nil else { return false }
        if base != base.uppercased() { return false }
        if isSceneHeading(base) || knownTransitions.contains(base) || base.hasSuffix("TO:") { return false }
        if base.hasSuffix(":") || base.hasSuffix(".") && base.count > 3 && !base.contains("DR.") && !base.contains("MR.") && !base.contains("MRS.") && !base.contains("MS.") { return false }
        return true
    }

    /// Normalises a character cue: strips "@", dual-dialogue caret and extensions; upper-cases.
    public static func cleanCue(_ cue: String) -> String {
        var t = cue.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("@") { t.removeFirst() }
        if t.hasSuffix("^") { t.removeLast() }
        t = t.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces).uppercased()
    }

    public static func parse(_ text: String) -> ScreenplayDocument {
        var doc = ScreenplayDocument()
        var body = text.replacingOccurrences(of: "\r\n", with: "\n")
        // Remove boneyard /* */ blocks.
        body = body.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        var lines = body.components(separatedBy: "\n")

        // Title page: "Key: value" lines at the very top, terminated by a blank line.
        if let first = lines.first, first.range(of: #"^(Title|Credit|Author|Authors|Source|Draft date|Contact|Copyright):"#, options: [.regularExpression, .caseInsensitive]) != nil {
            var i = 0
            var key: String?
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                let l = lines[i]
                if let colon = l.firstIndex(of: ":"), !l.hasPrefix(" ") && !l.hasPrefix("\t") {
                    key = String(l[..<colon]).trimmingCharacters(in: .whitespaces)
                    let v = String(l[l.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                    if let k = key { doc.titlePage[k] = v }
                } else if let k = key {
                    doc.titlePage[k, default: ""] += (doc.titlePage[k]!.isEmpty ? "" : "\n") + l.trimmingCharacters(in: .whitespaces)
                }
                i += 1
            }
            lines = Array(lines.dropFirst(i))
        }

        var elements: [ScreenplayElement] = []
        var i = 0
        func prevBlank(_ idx: Int) -> Bool { idx == 0 || lines[idx - 1].trimmingCharacters(in: .whitespaces).isEmpty }
        func nextNonBlank(_ idx: Int) -> Bool { idx + 1 < lines.count && !lines[idx + 1].trimmingCharacters(in: .whitespaces).isEmpty }

        while i < lines.count {
            let raw = lines[i]
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { i += 1; continue }
            if t == "===" { elements.append(.init(.pageBreak, "")); i += 1; continue }
            if t.hasPrefix("[[") && t.hasSuffix("]]") { elements.append(.init(.note, String(t.dropFirst(2).dropLast(2)))); i += 1; continue }
            if t.hasPrefix("#") { elements.append(.init(.section, t.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))); i += 1; continue }
            if t.hasPrefix("=") && !t.hasPrefix("===") { i += 1; continue } // synopsis lines are not printed
            if t.hasPrefix(">") && t.hasSuffix("<") {
                elements.append(.init(.centered, String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces))); i += 1; continue
            }
            if t.hasPrefix(">") { elements.append(.init(.transition, String(t.dropFirst()).trimmingCharacters(in: .whitespaces))); i += 1; continue }
            if prevBlank(i) && isSceneHeading(t) { elements.append(.init(.sceneHeading, t.hasPrefix(".") ? String(t.dropFirst()) : t)); i += 1; continue }
            if prevBlank(i) && t == t.uppercased() && (t.hasSuffix("TO:") || knownTransitions.contains(t)) && !nextNonBlank(i) {
                elements.append(.init(.transition, t)); i += 1; continue
            }
            if prevBlank(i) && nextNonBlank(i) && isCharacterCue(t) {
                elements.append(.init(.character, t.hasPrefix("@") ? String(t.dropFirst()) : t))
                i += 1
                var dialogueBuffer: [String] = []
                func flush() { if !dialogueBuffer.isEmpty { elements.append(.init(.dialogue, dialogueBuffer.joined(separator: " "))); dialogueBuffer = [] } }
                while i < lines.count {
                    let d = lines[i].trimmingCharacters(in: .whitespaces)
                    if d.isEmpty { break }
                    if d.hasPrefix("(") && d.hasSuffix(")") { flush(); elements.append(.init(.parenthetical, d)) }
                    else { dialogueBuffer.append(d) }
                    i += 1
                }
                flush()
                continue
            }
            // Action paragraph (forced with "!" allowed). Gather to blank line.
            var para: [String] = []
            while i < lines.count {
                let a = lines[i]
                let at = a.trimmingCharacters(in: .whitespaces)
                if at.isEmpty { break }
                para.append(at.hasPrefix("!") ? String(at.dropFirst()) : at)
                i += 1
            }
            elements.append(.init(.action, para.joined(separator: "\n")))
        }
        doc.elements = elements

        // Group into scenes.
        var scenes: [Scene] = []
        var currentAct: String?
        var n = 0
        for e in elements {
            if e.kind == .section { currentAct = e.text; continue }
            if e.kind == .sceneHeading {
                n += 1
                var number = n
                if let m = e.text.range(of: #"#(\d+)#\s*$"#, options: .regularExpression) {
                    let digits = e.text[m].filter(\.isNumber)
                    if let v = Int(digits) { number = v; n = v }
                }
                scenes.append(Scene(number: number, heading: SceneHeading.parse(e.text), elements: [], act: currentAct))
            } else if !scenes.isEmpty {
                scenes[scenes.count - 1].elements.append(e)
            } else if e.kind == .action || e.kind == .character || e.kind == .dialogue {
                // Content before the first heading becomes an implicit opening scene.
                n += 1
                scenes.append(Scene(number: n, heading: SceneHeading(raw: "INT. UNSPECIFIED - DAY", interior: true, exterior: false, location: "UNSPECIFIED", timeOfDay: "DAY"), elements: [e], act: currentAct))
            }
        }
        doc.scenes = scenes
        return doc
    }

    /// Render elements back to canonical Fountain with numbered scene headings.
    public static func format(_ doc: ScreenplayDocument, numberScenes: Bool = true) -> String {
        var out: [String] = []
        if !doc.titlePage.isEmpty {
            for k in ["Title", "Credit", "Author", "Source", "Draft date", "Copyright"] { if let v = doc.titlePage[k] { out.append("\(k): \(v)") } }
            out.append("")
        }
        var sceneN = 0
        var lastKind: ElementKind?
        for e in doc.elements {
            switch e.kind {
            case .sceneHeading:
                sceneN += 1
                let base = e.text.replacingOccurrences(of: #"\s*#[^#]+#\s*$"#, with: "", options: .regularExpression)
                out.append(""); out.append(numberScenes ? "\(base.uppercased()) #\(sceneN)#" : base.uppercased()); out.append("")
            case .action: if lastKind != nil && lastKind != .sceneHeading { out.append("") }; out.append(e.text)
            case .character: out.append(""); out.append(e.text.uppercased())
            case .parenthetical: out.append(e.text)
            case .dialogue: out.append(e.text)
            case .transition: out.append(""); out.append(e.text.uppercased().hasSuffix(":") || e.text.hasSuffix(".") ? e.text.uppercased() : "> " + e.text)
            case .section: out.append(""); out.append("# " + e.text)
            case .centered: out.append(""); out.append("> \(e.text) <")
            case .pageBreak: out.append(""); out.append("===")
            case .note: out.append(""); out.append("[[\(e.text)]]")
            }
            lastKind = e.kind
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Convert Final Draft (.fdx) XML to Fountain.
    public static func fountain(fromFDX xml: String) -> String {
        var out: [String] = []
        let pattern = #"<Paragraph[^>]*Type="([^"]+)"[^>]*>([\s\S]*?)</Paragraph>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return "" }
        let ns = xml as NSString
        for m in re.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
            let type = ns.substring(with: m.range(at: 1))
            let inner = ns.substring(with: m.range(at: 2))
            let text = TextCleaner.stripTags(inner).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            switch type {
            case "Scene Heading": out += ["", text.uppercased(), ""]
            case "Character": out += ["", text.uppercased()]
            case "Dialogue": out.append(text)
            case "Parenthetical": out.append(text.hasPrefix("(") ? text : "(\(text))")
            case "Transition": out += ["", "> " + text.uppercased()]
            default: out += ["", text]
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}
