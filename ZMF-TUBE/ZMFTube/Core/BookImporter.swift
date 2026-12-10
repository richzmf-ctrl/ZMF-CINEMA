import Foundation
import PDFKit
import Compression

// MARK: - Book library (stored in books.json)

struct SourceBook: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var author: String = ""
    var format: String
    var textFileName: String
    var wordCount: Int
    var rightsConfirmed: Bool = false
    var importedAt = Date()
}

/// A checkpointed book → screenplay adaptation. Every finished step is saved, so the job can resume.
struct AdaptationPlan: Identifiable, Codable, Hashable {
    var id = UUID()
    var bookID: UUID
    var isFeature: Bool = false
    var episodes: Int = 8
    var minutesPerEpisode: Double = 22
    var writeScripts: Bool = true
    var chunkSummaries: [String] = []
    var skippedChunks: Int = 0
    var productionID: UUID?
    var createdAt = Date()
}

struct BookLibrary: Codable, Hashable {
    var books: [SourceBook] = []
    var plans: [AdaptationPlan] = []
}

enum BookImportError: LocalizedError {
    case unreadable(String), noText(String)
    var errorDescription: String? {
        switch self {
        case .unreadable(let why): return "Could not read this file: \(why)"
        case .noText(let why): return why
        }
    }
}

// MARK: - Regex helpers

enum Rx {
    static let defaultOptions: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators]

    static func all(_ pattern: String, _ s: String, _ options: NSRegularExpression.Options = defaultOptions) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    static func replace(_ pattern: String, _ s: String, with template: String,
                        _ options: NSRegularExpression.Options = defaultOptions) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return s }
        let ns = s as NSString
        return re.stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: template)
    }

    /// Value of an XML/HTML attribute inside one tag.
    static func attr(_ name: String, _ tag: String) -> String? {
        let hits = all("(?<![\\w:-])" + name + "\\s*=\\s*[\"']([^\"']*)[\"']", tag)
        return hits.first.map { $0[1] }
    }
}

// MARK: - HTML → plain text

enum HTMLText {
    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
        "copy": "©", "eacute": "é", "egrave": "è", "aacute": "á", "agrave": "à", "uuml": "ü", "ouml": "ö", "ccedil": "ç"
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&"), let re = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);", options: []) else { return s }
        let out = NSMutableString(string: s)
        let matches = re.matches(in: s, options: [], range: NSRange(location: 0, length: (s as NSString).length))
        for m in matches.reversed() {
            let token = (s as NSString).substring(with: m.range(at: 1))
            var replacement: String? = nil
            if token.hasPrefix("#x") || token.hasPrefix("#X") {
                if let v = UInt32(token.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
            } else if token.hasPrefix("#") {
                if let v = UInt32(token.dropFirst(1)), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
            } else {
                replacement = named[token.lowercased()]
            }
            if let replacement { out.replaceCharacters(in: m.range, with: replacement) }
        }
        return out as String
    }

    static func plain(_ html: String) -> String {
        var s = html
        s = Rx.replace("<head\\b.*?</head>", s, with: " ")
        s = Rx.replace("<(script|style)\\b.*?</\\1>", s, with: " ")
        s = Rx.replace("<!--.*?-->", s, with: " ")
        s = Rx.replace("[\\r\\n\\t]+", s, with: " ")
        s = Rx.replace("<br\\s*/?>", s, with: "\n")
        s = Rx.replace("</(p|div|h[1-6]|li|tr|blockquote|section|title)\\s*>", s, with: "\n\n")
        s = Rx.replace("<[^>]+>", s, with: "")
        s = decodeEntities(s)
        s = Rx.replace("[ \\u00A0]{2,}", s, with: " ")
        s = Rx.replace(" ?\\n ?", s, with: "\n")
        s = Rx.replace("\\n{3,}", s, with: "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Minimal ZIP reader (EPUB is a ZIP). Stored and DEFLATE entries; no ZIP64, no encryption.

struct MiniZip {
    struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
    }

    let data: Data
    private(set) var entries: [String: Entry] = [:]

    private func u16(_ o: Int) -> Int {
        guard o >= 0, o + 2 <= data.count else { return 0 }
        let b = data.startIndex + o
        return Int(data[b]) | (Int(data[b + 1]) << 8)
    }

    private func u32(_ o: Int) -> Int {
        guard o >= 0, o + 4 <= data.count else { return 0 }
        let b = data.startIndex + o
        return Int(data[b]) | (Int(data[b + 1]) << 8) | (Int(data[b + 2]) << 16) | (Int(data[b + 3]) << 24)
    }

    init(data: Data) throws {
        self.data = data
        let n = data.count
        guard n >= 22 else { throw BookImportError.unreadable("not a ZIP archive") }
        var eocd = -1
        var i = n - 22
        let limit = max(0, n - 22 - 65_535)
        while i >= limit {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw BookImportError.unreadable("ZIP directory not found") }
        let count = u16(eocd + 10)
        var o = u32(eocd + 16)
        if o == 0xFFFF_FFFF || count == 0xFFFF { throw BookImportError.unreadable("ZIP64 archives are not supported") }
        var found: [String: Entry] = [:]
        for _ in 0..<count {
            guard o + 46 <= n, u32(o) == 0x0201_4b50 else { break }
            let method = u16(o + 10)
            let comp = u32(o + 20)
            let uncomp = u32(o + 24)
            let nameLen = u16(o + 28), extraLen = u16(o + 30), commentLen = u16(o + 32)
            let local = u32(o + 42)
            guard o + 46 + nameLen <= n else { break }
            let nameData = data.subdata(in: (data.startIndex + o + 46)..<(data.startIndex + o + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            found[name] = Entry(name: name, method: method, compressedSize: comp, uncompressedSize: uncomp, localOffset: local)
            o += 46 + nameLen + extraLen + commentLen
        }
        entries = found
    }

    func contents(of name: String) throws -> Data {
        guard let e = entries[name] else { throw BookImportError.unreadable("missing \(name)") }
        let o = e.localOffset
        guard o + 30 <= data.count, u32(o) == 0x0403_4b50 else { throw BookImportError.unreadable("bad ZIP entry \(name)") }
        let start = o + 30 + u16(o + 26) + u16(o + 28)
        guard start + e.compressedSize <= data.count else { throw BookImportError.unreadable("truncated ZIP entry \(name)") }
        let comp = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))
        if e.method == 0 { return comp }
        guard e.method == 8 else { throw BookImportError.unreadable("unsupported ZIP compression in \(name)") }
        let size = e.uncompressedSize
        if size == 0 { return Data() }
        guard size < 200_000_000 else { throw BookImportError.unreadable("entry too large: \(name)") }
        var out = Data(count: size)
        let written: Int = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            comp.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(d, size, s, comp.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw BookImportError.unreadable("could not decompress \(name)") }
        return out
    }
}

// MARK: - Importer

enum BookImporter {
    struct Extracted {
        var title: String
        var author: String
        var text: String
        var format: String
    }

    /// Copies a picked file (or EPUB folder package) into the app's work folder so it can be read after the
    /// Files permission ends. iCloud files are downloaded by the file coordinator first.
    static func localCopy(of url: URL) throws -> URL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = AppPaths.work.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { readable in
            do { try FileManager.default.copyItem(at: readable, to: dest) } catch { copyError = error }
        }
        if let coordError { throw BookImportError.unreadable(coordError.localizedDescription) }
        if let copyError { throw BookImportError.unreadable(copyError.localizedDescription) }
        return dest
    }

    /// Detects the format from the file's contents, not its name, so mislabeled files still import.
    static func extract(from url: URL) throws -> Extracted {
        let fallback = url.deletingPathExtension().lastPathComponent
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw BookImportError.unreadable("the file is not available on this iPhone (if it is in iCloud, download it in Files first)")
        }
        var result: Extracted
        if isDir.boolValue {
            // Some EPUBs (for example ones saved by Apple apps) are folders instead of ZIP files.
            let root = url
            result = try epub(fallbackTitle: fallback) { path in
                try? Data(contentsOf: root.appendingPathComponent(path))
            }
        } else {
            let data: Data
            do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch { throw BookImportError.unreadable(error.localizedDescription) }
            let head = [UInt8](data.prefix(4))
            if head.starts(with: [0x25, 0x50, 0x44, 0x46]) {            // %PDF
                result = try pdf(url, fallbackTitle: fallback)
            } else if head.starts(with: [0x50, 0x4B]) {                 // PK (ZIP → EPUB)
                result = try epub(data: data, fallbackTitle: fallback)
            } else if url.pathExtension.lowercased() == "pdf" {
                result = try pdf(url, fallbackTitle: fallback)
            } else {
                let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                result = Extracted(title: fallback, author: "", text: text, format: "Text")
            }
        }
        result.text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.text.count < 200 {
            throw BookImportError.noText("No readable text was found in this file. If it is a scanned PDF (pages are pictures) there is no text to read, and copy-protected books cannot be read.")
        }
        return result
    }

    static func pdf(_ url: URL, fallbackTitle: String) throws -> Extracted {
        guard let doc = PDFDocument(url: url) else { throw BookImportError.unreadable("not a valid PDF") }
        if doc.isLocked { throw BookImportError.unreadable("the PDF is password protected") }
        var parts: [String] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                if let s = doc.page(at: i)?.string, !s.isEmpty { parts.append(s) }
            }
        }
        let attrs = doc.documentAttributes
        let title = (attrs?[PDFDocumentAttribute.titleAttribute] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let author = (attrs?[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
        return Extracted(title: title.isEmpty ? fallbackTitle : title, author: author, text: parts.joined(separator: "\n\n"), format: "PDF")
    }

    static func normalize(_ path: String) -> String {
        var out: [String] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { if !out.isEmpty { out.removeLast() }; continue }
            out.append(String(part))
        }
        return out.joined(separator: "/")
    }

    static func string(_ data: Data) -> String {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    static func epub(data: Data, fallbackTitle: String) throws -> Extracted {
        let zip = try MiniZip(data: data)
        // Exact name first, then a case-insensitive match (some EPUBs disagree with themselves about case).
        let lowered = Dictionary(zip.entries.keys.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        return try epub(fallbackTitle: fallbackTitle) { path in
            if zip.entries[path] != nil { return try? zip.contents(of: path) }
            if let alt = lowered[path.lowercased()] { return try? zip.contents(of: alt) }
            return nil
        }
    }

    /// EPUB parsing over any container: `read` returns the bytes of a path inside the book, or nil.
    static func epub(fallbackTitle: String, read: (String) -> Data?) throws -> Extracted {
        if read("META-INF/encryption.xml") != nil, read("META-INF/rights.xml") != nil {
            throw BookImportError.unreadable("this EPUB is copy-protected (DRM). ZMF TUBE does not remove DRM.")
        }
        guard let containerData = read("META-INF/container.xml") else {
            throw BookImportError.unreadable("this is not an EPUB (META-INF/container.xml is missing)")
        }
        let container = string(containerData)
        guard let opfRaw = Rx.all("<rootfile\\b[^>]*>", container).compactMap({ Rx.attr("full-path", $0[0]) }).first else {
            throw BookImportError.unreadable("EPUB has no package file")
        }
        let opfPath = normalize(opfRaw.removingPercentEncoding ?? opfRaw)
        guard let opfData = read(opfPath) else { throw BookImportError.unreadable("EPUB package file \(opfPath) is missing") }
        let opf = string(opfData)
        let dir = (opfPath as NSString).deletingLastPathComponent

        var hrefByID: [String: String] = [:]
        var htmlHrefs: [String] = []
        for tag in Rx.all("<item\\b[^>]*>", opf) {
            guard let href = Rx.attr("href", tag[0]) else { continue }
            if let id = Rx.attr("id", tag[0]) { hrefByID[id] = href }
            let type = (Rx.attr("media-type", tag[0]) ?? "").lowercased()
            if type.contains("html") { htmlHrefs.append(href) }
        }
        var order = Rx.all("<itemref\\b[^>]*>", opf).compactMap { Rx.attr("idref", $0[0]) }.compactMap { hrefByID[$0] }
        if order.isEmpty { order = htmlHrefs }      // broken spine: fall back to manifest order
        guard !order.isEmpty else { throw BookImportError.unreadable("EPUB has no readable chapters") }

        var parts: [String] = []
        for item in order {
            var href = item
            if let hash = href.firstIndex(of: "#") { href = String(href[..<hash]) }
            href = HTMLText.decodeEntities(href)
            let decoded = href.removingPercentEncoding ?? href
            var raw: Data? = nil
            for candidate in [decoded, href] where raw == nil {
                raw = read(normalize(dir.isEmpty ? candidate : dir + "/" + candidate))
            }
            guard let raw else { continue }
            let text = HTMLText.plain(string(raw))
            if !text.isEmpty { parts.append(text) }
        }
        let title = Rx.all("<dc:title[^>]*>(.*?)</dc:title>", opf).first.map { HTMLText.plain($0[1]) } ?? ""
        let author = Rx.all("<dc:creator[^>]*>(.*?)</dc:creator>", opf).first.map { HTMLText.plain($0[1]) } ?? ""
        return Extracted(title: title.isEmpty ? fallbackTitle : title, author: author, text: parts.joined(separator: "\n\n"), format: "EPUB")
    }
}

// MARK: - Shared import entry point (file picker and "Open in ZMF TUBE")

extension AppStore {
    /// Imports a book and returns a message for the user. Never throws: failures come back as the message.
    func importBook(from url: URL) async -> (ok: Bool, message: String) {
        do {
            let ex = try await Task.detached(priority: .userInitiated) { () -> BookImporter.Extracted in
                let local = try BookImporter.localCopy(of: url)
                defer { try? FileManager.default.removeItem(at: local) }
                var e = try BookImporter.extract(from: local)
                // The work copy has a random prefix; prefer the original file name as the fallback title.
                let original = url.deletingPathExtension().lastPathComponent
                if e.title.hasSuffix(original) { e.title = original }
                return e
            }.value
            let name = UUID().uuidString + ".txt"
            try ex.text.write(to: AppPaths.books.appendingPathComponent(name), atomically: true, encoding: .utf8)
            let words = ex.text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
            var lib = library
            lib.books.insert(SourceBook(title: ex.title, author: ex.author, format: ex.format, textFileName: name, wordCount: words), at: 0)
            library = lib
            return (true, "Imported \"\(ex.title)\" (\(ex.format)) — \(words.formatted()) words.")
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
