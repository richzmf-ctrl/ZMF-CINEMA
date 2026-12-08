// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Local book/screenplay text extraction (spec §7): EPUB (spine order), DOCX, TXT, Fountain,
// FDX; PDF text is extracted by the app with PDFKit and passed to `ChapterSplitter`.
// Nothing leaves the device.

import Foundation

public enum TextCleaner {
    public static func stripTags(_ html: String) -> String {
        var s = html
        s = s.replacingOccurrences(of: #"<(script|style|head)[\s\S]*?</\1>"#, with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"</(p|div|h[1-6]|li|blockquote|tr)>"#, with: "\n\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(s)
    }

    public static func decodeEntities(_ s: String) -> String {
        var out = s
        let map = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&#39;": "'",
                   "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“"]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#) {
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                if let v = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10), let u = Unicode.Scalar(v) { result += String(Character(u)) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        return out
    }

    public static func normalize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        t = t.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum ImportedKind: String, Codable, Sendable { case book, screenplay }

public struct ImportedDocument: Sendable {
    public var title: String
    public var kind: ImportedKind
    public var chapters: [Chapter]
    public var fountain: String?
    public init(title: String, kind: ImportedKind, chapters: [Chapter], fountain: String? = nil) {
        self.title = title; self.kind = kind; self.chapters = chapters; self.fountain = fountain
    }
    public var fullText: String { chapters.map(\.text).joined(separator: "\n\n") }
}

public enum ImportError: Error, LocalizedError {
    case unsupported(String), empty, malformed(String)
    public var errorDescription: String? {
        switch self {
        case .unsupported(let e): "Unsupported file type: .\(e)"
        case .empty: "No text could be extracted from this file."
        case .malformed(let s): "Malformed document: \(s)"
        }
    }
}

public enum ChapterSplitter {
    static let headingPattern = #"(?m)^\s*((?:CHAPTER|Chapter|PART|Part|BOOK|Book)\s+(?:[0-9]+|[IVXLCDM]+|[A-Za-z\-]+)\b[^\n]{0,80}|PROLOGUE|Prologue|EPILOGUE|Epilogue)\s*$"#

    /// Chapter-aware split. Falls back to ~3,000-word sections so no single LLM call ever has to
    /// hold the whole novel (spec §7).
    public static func split(_ text: String, maxWords: Int = 3000) -> [Chapter] {
        let t = TextCleaner.normalize(text)
        guard !t.isEmpty else { return [] }
        var chapters: [Chapter] = []
        if let re = try? NSRegularExpression(pattern: headingPattern) {
            let ns = t as NSString
            let matches = re.matches(in: t, range: NSRange(location: 0, length: ns.length))
            if matches.count >= 2 {
                if matches[0].range.location > 200 {
                    chapters.append(Chapter(index: 0, title: "Opening", text: ns.substring(to: matches[0].range.location).trimmingCharacters(in: .whitespacesAndNewlines)))
                }
                for (i, m) in matches.enumerated() {
                    let start = m.range.location + m.range.length
                    let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
                    let body = ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespacesAndNewlines)
                    chapters.append(Chapter(index: chapters.count, title: ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces), text: body))
                }
            }
        }
        if chapters.isEmpty { chapters = [Chapter(index: 0, title: "Section 1", text: t)] }
        // Sub-split oversized chapters on paragraph boundaries.
        var out: [Chapter] = []
        for ch in chapters {
            if ch.wordCount <= maxWords { out.append(Chapter(index: out.count, title: ch.title, text: ch.text)); continue }
            var part: [String] = []
            var words = 0
            var n = 1
            for para in ch.text.components(separatedBy: "\n\n") {
                let w = para.split(whereSeparator: { $0.isWhitespace }).count
                if words + w > maxWords && !part.isEmpty {
                    out.append(Chapter(index: out.count, title: "\(ch.title) (part \(n))", text: part.joined(separator: "\n\n")))
                    part = []; words = 0; n += 1
                }
                part.append(para); words += w
            }
            if !part.isEmpty { out.append(Chapter(index: out.count, title: n > 1 ? "\(ch.title) (part \(n))" : ch.title, text: part.joined(separator: "\n\n"))) }
        }
        return out.filter { !$0.text.isEmpty }
    }
}

public enum DocumentImporter {
    /// Import any supported non-PDF document from disk. PDF is handled by the app (PDFKit).
    public static func importFile(at url: URL) throws -> ImportedDocument {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent
        switch ext {
        case "txt", "text", "md":
            let s = try readText(url)
            if looksLikeScreenplay(s) { return ImportedDocument(title: title, kind: .screenplay, chapters: [], fountain: s) }
            return ImportedDocument(title: title, kind: .book, chapters: ChapterSplitter.split(s))
        case "fountain", "spmd":
            return ImportedDocument(title: title, kind: .screenplay, chapters: [], fountain: try readText(url))
        case "fdx":
            return ImportedDocument(title: title, kind: .screenplay, chapters: [], fountain: FountainParser.fountain(fromFDX: try readText(url)))
        case "epub": return try epub(url, title: title)
        case "docx":
            let text = try docxText(url)
            if looksLikeScreenplay(text) { return ImportedDocument(title: title, kind: .screenplay, chapters: [], fountain: text) }
            return ImportedDocument(title: title, kind: .book, chapters: ChapterSplitter.split(text))
        default: throw ImportError.unsupported(ext)
        }
    }

    public static func fromPlainText(_ text: String, title: String) -> ImportedDocument {
        looksLikeScreenplay(text)
            ? ImportedDocument(title: title, kind: .screenplay, chapters: [], fountain: text)
            : ImportedDocument(title: title, kind: .book, chapters: ChapterSplitter.split(text))
    }

    static func readText(_ url: URL) throws -> String {
        let d = try Data(contentsOf: url)
        if let s = String(data: d, encoding: .utf8) { return s }
        if let s = String(data: d, encoding: .windowsCP1252) { return s }
        return String(decoding: d, as: UTF8.self)
    }

    /// Heuristic: ≥3 scene headings and ≥3 character cues.
    public static func looksLikeScreenplay(_ s: String) -> Bool {
        let doc = FountainParser.parse(s)
        let cues = doc.elements.filter { $0.kind == .character }.count
        return doc.elements.filter { $0.kind == .sceneHeading }.count >= 3 && cues >= 3
    }

    public static func docxText(_ url: URL) throws -> String {
        let zip = try ZipArchive(url: url)
        guard let e = zip.entry("word/document.xml") else { throw ImportError.malformed("missing word/document.xml") }
        let xml = String(decoding: try zip.data(for: e), as: UTF8.self)
        var s = xml.replacingOccurrences(of: #"<w:tab/>"#, with: "\t", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<w:br[^>]*/>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"</w:p>"#, with: "\n\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let text = TextCleaner.normalize(TextCleaner.decodeEntities(s))
        guard !text.isEmpty else { throw ImportError.empty }
        return text
    }

    public static func epub(_ url: URL, title fallbackTitle: String) throws -> ImportedDocument {
        let zip = try ZipArchive(url: url)
        guard let containerEntry = zip.entry("META-INF/container.xml") else { throw ImportError.malformed("missing container.xml") }
        let container = String(decoding: try zip.data(for: containerEntry), as: UTF8.self)
        guard let opfPath = firstMatch(#"full-path="([^"]+)""#, in: container), let opfEntry = zip.entry(opfPath) else { throw ImportError.malformed("missing OPF") }
        let opf = String(decoding: try zip.data(for: opfEntry), as: UTF8.self)
        let base = (opfPath as NSString).deletingLastPathComponent
        let title = firstMatch(#"<dc:title[^>]*>([^<]+)</dc:title>"#, in: opf).map(TextCleaner.decodeEntities) ?? fallbackTitle
        var manifest: [String: String] = [:]
        if let re = try? NSRegularExpression(pattern: #"<item\b[^>]*>"#) {
            let ns = opf as NSString
            for m in re.matches(in: opf, range: NSRange(location: 0, length: ns.length)) {
                let tag = ns.substring(with: m.range)
                if let id = firstMatch(#"\bid="([^"]+)""#, in: tag), let href = firstMatch(#"\bhref="([^"]+)""#, in: tag) { manifest[id] = href }
            }
        }
        var spine: [String] = []
        if let re = try? NSRegularExpression(pattern: #"<itemref\b[^>]*idref="([^"]+)""#) {
            let ns = opf as NSString
            for m in re.matches(in: opf, range: NSRange(location: 0, length: ns.length)) { spine.append(ns.substring(with: m.range(at: 1))) }
        }
        var chapters: [Chapter] = []
        for idref in spine {
            guard let href = manifest[idref]?.removingPercentEncoding ?? manifest[idref] else { continue }
            let path = base.isEmpty ? href : base + "/" + href
            guard let e = zip.entry(path) else { continue }
            let html = String(decoding: try zip.data(for: e), as: UTF8.self)
            let text = TextCleaner.normalize(TextCleaner.stripTags(html))
            guard text.split(separator: " ").count > 40 else { continue } // skip covers, TOC stubs
            let heading = firstMatch(#"<h[1-3][^>]*>([\s\S]*?)</h[1-3]>"#, in: html).map { TextCleaner.normalize(TextCleaner.stripTags($0)) }
            chapters.append(Chapter(index: chapters.count, title: heading?.isEmpty == false ? heading! : "Chapter \(chapters.count + 1)", text: text))
        }
        guard !chapters.isEmpty else { throw ImportError.empty }
        // Re-split oversized spine items.
        var final: [Chapter] = []
        for c in chapters {
            if c.wordCount > 3000 {
                for sub in ChapterSplitter.split(c.text) { final.append(Chapter(index: final.count, title: c.title + (sub.title.contains("part") ? " · " + sub.title : ""), text: sub.text)) }
            } else { final.append(Chapter(index: final.count, title: c.title, text: c.text)) }
        }
        return ImportedDocument(title: title, kind: .book, chapters: final)
    }

    static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)), m.numberOfRanges > 1 else { return nil }
        return (s as NSString).substring(with: m.range(at: 1))
    }
}

public enum StoryBibleBuilder {
    /// Rule-based first pass: proper-noun frequency for characters, "in/at the X" for locations.
    /// The LLM pass (J.A.R.V.I.S. Adaptation Director) later fills summaries/events per chapter.
    public static func build(title: String, chapters: [Chapter]) -> StoryBible {
        var bible = StoryBible(sourceTitle: title)
        bible.chapters = chapters
        var counts: [String: (Int, Set<Int>)] = [:]
        let common: Set<String> = ["The", "A", "An", "And", "But", "He", "She", "They", "It", "I", "We", "You", "His", "Her", "Their", "Then", "When",
                                   "What", "Where", "Why", "How", "This", "That", "There", "Here", "In", "On", "At", "Of", "For", "With", "As", "If",
                                   "Chapter", "Part", "Mr", "Mrs", "Ms", "Dr", "Yes", "No", "Oh", "My", "Not", "So", "Now", "One", "All", "Do", "Did",
                                   "Was", "Is", "Be", "To", "From", "By", "After", "Before", "Once", "Still", "Just", "Maybe", "Even", "Our", "Your",
                                   "Later", "Suddenly", "Meanwhile", "Afterwards", "Soon", "Today", "Tonight", "Tomorrow", "Yesterday", "Finally",
                                   "Inside", "Outside", "Behind", "Again", "Perhaps", "Instead", "Only", "Every", "Some", "Each", "Never", "Always",
                                   "Sometimes", "Although", "Because", "While", "Until", "Since", "Though", "Without", "Through", "During", "Nothing",
                                   "Everyone", "Someone", "Nobody", "Everything", "Something", "Upon", "Across", "Around", "Under", "Over",
                                   "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday", "God", "Christmas", "Lord", "Sir", "Miss"]
        let re = try! NSRegularExpression(pattern: #"\b([A-Z][a-z]{2,})(?:\s([A-Z][a-z]{2,}))?\b"#)
        var locs: [String: Int] = [:]
        let locRe = try! NSRegularExpression(pattern: #"\b(?:in|at|into|inside|outside)\s+the\s+([a-z]+(?:\s[a-z]+)?)\b"#)
        let locationNouns: Set<String> = ["kitchen", "house", "garden", "forest", "church", "school", "office", "station", "street", "castle", "village",
                                          "city", "bar", "tavern", "hospital", "bedroom", "library", "hall", "beach", "harbor", "market", "shop", "palace",
                                          "barn", "field", "river", "mountain", "cabin", "apartment", "car", "train", "ship", "courtroom", "park", "inn", "attic", "cellar"]
        for ch in chapters {
            let ns = ch.text as NSString
            for m in re.matches(in: ch.text, range: NSRange(location: 0, length: ns.length)) {
                let first = ns.substring(with: m.range(at: 1))
                let second = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
                let name: String
                if common.contains(first) {
                    // "Later Anna" → "Anna"
                    guard let s2 = second, !common.contains(s2) else { continue }
                    name = s2
                } else if let s2 = second, !common.contains(s2) {
                    name = first + " " + s2
                } else {
                    name = first
                }
                var e = counts[name] ?? (0, [])
                e.0 += 1; e.1.insert(ch.index); counts[name] = e
            }
            for m in locRe.matches(in: ch.text, range: NSRange(location: 0, length: ns.length)) {
                let place = ns.substring(with: m.range(at: 1))
                if let last = place.split(separator: " ").last, locationNouns.contains(String(last)) { locs[place, default: 0] += 1 }
            }
            bible.notes.append(ChapterNotes(index: ch.index, title: ch.title))
        }
        bible.characters = counts.filter { $0.value.0 >= 3 }.sorted { $0.value.0 > $1.value.0 }.prefix(40).map {
            var c = BibleCharacter(name: $0.key); c.mentions = $0.value.0; c.chapters = $0.value.1.sorted(); return c
        }
        bible.locations = locs.sorted { $0.value > $1.value }.prefix(25).map { $0.key.capitalized }
        return bible
    }
}
