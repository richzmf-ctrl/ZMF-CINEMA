// ZMF Hollywood Studios — Mago Mobile Edition
// Copyright (C) 2026 ZMF Hollywood Studios. SPDX-License-Identifier: AGPL-3.0-only
//
// Pure-Swift ZIP reader + DEFLATE (RFC 1951) decoder. Used for EPUB and DOCX book import and
// for installing Core ML model archives (e.g. Apple's compiled Stable Diffusion zips) without
// any third-party code. Entries are streamed from disk, so multi-GB archives are fine.

import Foundation

public enum ZipError: Error, LocalizedError {
    case notZip, corrupt(String), unsupported(String), crcMismatch(String)
    public var errorDescription: String? {
        switch self {
        case .notZip: "Not a ZIP archive."
        case .corrupt(let s): "Corrupt archive: \(s)"
        case .unsupported(let s): "Unsupported ZIP feature: \(s)"
        case .crcMismatch(let s): "CRC check failed for \(s)"
        }
    }
}

public struct ZipEntry: Sendable {
    public var path: String
    public var method: UInt16
    public var compressedSize: UInt64
    public var uncompressedSize: UInt64
    public var crc32: UInt32
    public var localHeaderOffset: UInt64
    public var isDirectory: Bool { path.hasSuffix("/") }
}

public final class ZipArchive {
    private let handle: FileHandle
    public let entries: [ZipEntry]

    public init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        entries = try ZipArchive.readCentralDirectory(handle)
    }
    deinit { try? handle.close() }

    private static func le16(_ d: Data, _ o: Int) -> UInt16 { UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8 }
    private static func le32(_ d: Data, _ o: Int) -> UInt32 { UInt32(le16(d, o)) | UInt32(le16(d, o + 2)) << 16 }
    private static func le64(_ d: Data, _ o: Int) -> UInt64 { UInt64(le32(d, o)) | UInt64(le32(d, o + 4)) << 32 }

    private static func read(_ h: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        try h.seek(toOffset: offset)
        return try h.read(upToCount: count) ?? Data()
    }

    static func readCentralDirectory(_ h: FileHandle) throws -> [ZipEntry] {
        let size = try h.seekToEnd()
        let tailLen = Int(min(size, 65_557))
        let tail = try read(h, at: size - UInt64(tailLen), count: tailLen)
        var eocd = -1
        var i = tail.count - 22
        while i >= 0 { if le32(tail, i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw ZipError.notZip }
        var count = UInt64(le16(tail, eocd + 10))
        var cdSize = UInt64(le32(tail, eocd + 12))
        var cdOffset = UInt64(le32(tail, eocd + 16))
        // ZIP64
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF, eocd >= 20, le32(tail, eocd - 20) == 0x07064b50 {
            let z64off = le64(tail, eocd - 20 + 8)
            let z = try read(h, at: z64off, count: 56)
            guard z.count >= 56, le32(z, 0) == 0x06064b50 else { throw ZipError.corrupt("zip64 end record") }
            count = le64(z, 32); cdSize = le64(z, 40); cdOffset = le64(z, 48)
        }
        let cd = try read(h, at: cdOffset, count: Int(cdSize))
        var entries: [ZipEntry] = []
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, le32(cd, p) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
            let method = le16(cd, p + 10)
            let crc = le32(cd, p + 16)
            var csize = UInt64(le32(cd, p + 20)), usize = UInt64(le32(cd, p + 24))
            let nlen = Int(le16(cd, p + 28)), xlen = Int(le16(cd, p + 30)), clen = Int(le16(cd, p + 32))
            var off = UInt64(le32(cd, p + 42))
            let nameData = cd.subdata(in: (cd.startIndex + p + 46)..<(cd.startIndex + p + 46 + nlen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            // zip64 extra field
            var x = p + 46 + nlen
            let xend = x + xlen
            while x + 4 <= xend {
                let tag = le16(cd, x), len = Int(le16(cd, x + 2))
                if tag == 0x0001 {
                    var q = x + 4
                    if usize == 0xFFFF_FFFF { usize = le64(cd, q); q += 8 }
                    if csize == 0xFFFF_FFFF { csize = le64(cd, q); q += 8 }
                    if off == 0xFFFF_FFFF { off = le64(cd, q) }
                }
                x += 4 + len
            }
            entries.append(ZipEntry(path: name, method: method, compressedSize: csize, uncompressedSize: usize, crc32: crc, localHeaderOffset: off))
            p += 46 + nlen + xlen + clen
        }
        return entries
    }

    private func dataOffset(_ e: ZipEntry) throws -> UInt64 {
        let h = try ZipArchive.read(handle, at: e.localHeaderOffset, count: 30)
        guard h.count == 30, ZipArchive.le32(h, 0) == 0x04034b50 else { throw ZipError.corrupt("local header for \(e.path)") }
        return e.localHeaderOffset + 30 + UInt64(ZipArchive.le16(h, 26)) + UInt64(ZipArchive.le16(h, 28))
    }

    public func entry(_ path: String) -> ZipEntry? {
        entries.first { $0.path == path } ?? entries.first { $0.path.lowercased() == path.lowercased() }
    }

    /// Whole entry in memory (for small files: XML, OPF, XHTML).
    public func data(for e: ZipEntry) throws -> Data {
        var out = Data()
        try stream(e) { out.append($0) }
        return out
    }

    /// Stream an entry's decompressed bytes in chunks, verifying CRC-32.
    public func stream(_ e: ZipEntry, _ sink: (Data) throws -> Void) throws {
        let start = try dataOffset(e)
        try handle.seek(toOffset: start)
        var crc = CRC32()
        switch e.method {
        case 0:
            var remaining = e.compressedSize
            while remaining > 0 {
                let n = Int(min(remaining, 1 << 20))
                guard let d = try handle.read(upToCount: n), !d.isEmpty else { throw ZipError.corrupt("truncated \(e.path)") }
                crc.update(d); try sink(d); remaining -= UInt64(d.count)
            }
        case 8:
            var remaining = e.compressedSize
            let reader = BitReader {
                guard remaining > 0 else { return nil }
                let n = Int(min(remaining, 1 << 20))
                guard let d = try? self.handle.read(upToCount: n), !d.isEmpty else { return nil }
                remaining -= UInt64(d.count)
                return d
            }
            var inflater = Inflater(reader: reader)
            try inflater.run { chunk in crc.update(chunk); try sink(chunk) }
        default:
            throw ZipError.unsupported("compression method \(e.method) in \(e.path)")
        }
        if e.crc32 != 0 && crc.value != e.crc32 { throw ZipError.crcMismatch(e.path) }
    }

    /// Extract everything under `destination`, refusing path traversal.
    public func extractAll(to destination: URL, progress: ((Double) -> Void)? = nil) throws {
        let fm = FileManager.default
        let total = max(1, entries.reduce(UInt64(0)) { $0 + $1.uncompressedSize })
        var done: UInt64 = 0
        let root = destination.standardizedFileURL.path
        for e in entries {
            let target = destination.appendingPathComponent(e.path).standardizedFileURL
            guard target.path.hasPrefix(root), !e.path.contains("../") else { throw ZipError.corrupt("unsafe path \(e.path)") }
            if e.isDirectory { try fm.createDirectory(at: target, withIntermediateDirectories: true); continue }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: target.path, contents: nil)
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            try stream(e) { chunk in try out.write(contentsOf: chunk); done += UInt64(chunk.count); progress?(Double(done) / Double(total)) }
        }
    }
}

public struct CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    private var crc: UInt32 = 0xFFFF_FFFF
    public init() {}
    public mutating func update(_ d: Data) {
        var c = crc
        d.withUnsafeBytes { buf in for b in buf { c = CRC32.table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
        crc = c
    }
    public var value: UInt32 { crc ^ 0xFFFF_FFFF }
}

final class BitReader {
    private var buf: [UInt8] = []
    private var pos = 0
    private var bitBuf: UInt64 = 0
    private var bitCount = 0
    private let more: () -> Data?
    private var exhausted = false
    init(_ more: @escaping () -> Data?) { self.more = more }

    private func refill() -> Bool {
        if pos < buf.count { return true }
        guard !exhausted, let d = more(), !d.isEmpty else { exhausted = true; return false }
        buf = [UInt8](d); pos = 0
        return true
    }
    func bits(_ n: Int) throws -> Int {
        while bitCount < n {
            guard refill() else { throw ZipError.corrupt("unexpected end of deflate stream") }
            bitBuf |= UInt64(buf[pos]) << UInt64(bitCount); pos += 1; bitCount += 8
        }
        let v = Int(bitBuf & ((1 << UInt64(n)) - 1))
        bitBuf >>= UInt64(n); bitCount -= n
        return v
    }
    func bit() throws -> Int { try bits(1) }
    func alignToByte() { let r = bitCount % 8; bitBuf >>= UInt64(r); bitCount -= r }
    func byte() throws -> UInt8 { UInt8(try bits(8)) }
}

struct Huffman {
    var counts = [Int](repeating: 0, count: 16)
    var symbols: [Int]
    init(lengths: [Int]) {
        symbols = [Int](repeating: 0, count: lengths.count)
        for l in lengths { counts[l] += 1 }
        counts[0] = 0
        var offs = [Int](repeating: 0, count: 16)
        for i in 1..<16 { offs[i] = offs[i - 1] + counts[i - 1] }
        for (s, l) in lengths.enumerated() where l != 0 { symbols[offs[l]] = s; offs[l] += 1 }
    }
    func decode(_ r: BitReader) throws -> Int {
        var code = 0, first = 0, index = 0
        for len in 1..<16 {
            code |= try r.bit()
            let count = counts[len]
            if code - count < first { return symbols[index + (code - first)] }
            index += count; first += count; first <<= 1; code <<= 1
        }
        throw ZipError.corrupt("bad huffman code")
    }
}

struct Inflater {
    let r: BitReader
    var window = [UInt8](repeating: 0, count: 32768)
    var wpos = 0
    var out: [UInt8] = []
    init(reader: BitReader) { r = reader; out.reserveCapacity(1 << 16) }

    static let lbase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lext = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let dbase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let dext = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let fixedLit: Huffman = {
        var l = [Int](repeating: 8, count: 288)
        for i in 144..<256 { l[i] = 9 }; for i in 256..<280 { l[i] = 7 }
        return Huffman(lengths: l)
    }()
    static let fixedDist = Huffman(lengths: [Int](repeating: 5, count: 30))

    mutating func emit(_ b: UInt8, _ sink: (Data) throws -> Void) rethrows {
        window[wpos] = b; wpos = (wpos + 1) & 32767
        out.append(b)
        if out.count >= 1 << 16 { try sink(Data(out)); out.removeAll(keepingCapacity: true) }
    }

    mutating func run(_ sink: (Data) throws -> Void) throws {
        var last = 0
        repeat {
            last = try r.bit()
            let type = try r.bits(2)
            switch type {
            case 0:
                r.alignToByte()
                let len = try r.bits(16); _ = try r.bits(16)
                for _ in 0..<len { let b = try r.byte(); try emit(b, sink) }
            case 1: try codes(Inflater.fixedLit, Inflater.fixedDist, sink)
            case 2:
                let hlit = try r.bits(5) + 257, hdist = try r.bits(5) + 1, hclen = try r.bits(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var cl = [Int](repeating: 0, count: 19)
                for i in 0..<hclen { cl[order[i]] = try r.bits(3) }
                let clh = Huffman(lengths: cl)
                var lens: [Int] = []
                while lens.count < hlit + hdist {
                    let sym = try clh.decode(r)
                    switch sym {
                    case 0..<16: lens.append(sym)
                    case 16:
                        guard let prev = lens.last else { throw ZipError.corrupt("repeat with no previous length") }
                        let n = try r.bits(2); lens += [Int](repeating: prev, count: 3 + n)
                    case 17: let n = try r.bits(3); lens += [Int](repeating: 0, count: 3 + n)
                    default: let n = try r.bits(7); lens += [Int](repeating: 0, count: 11 + n)
                    }
                }
                try codes(Huffman(lengths: Array(lens[0..<hlit])), Huffman(lengths: Array(lens[hlit..<(hlit + hdist)])), sink)
            default: throw ZipError.corrupt("invalid block type")
            }
        } while last == 0
        if !out.isEmpty { try sink(Data(out)); out.removeAll() }
    }

    mutating func codes(_ lit: Huffman, _ dist: Huffman, _ sink: (Data) throws -> Void) throws {
        while true {
            let sym = try lit.decode(r)
            if sym < 256 { try emit(UInt8(sym), sink) }
            else if sym == 256 { return }
            else {
                let li = sym - 257
                guard li < 29 else { throw ZipError.corrupt("bad length symbol") }
                let len = try Inflater.lbase[li] + r.bits(Inflater.lext[li])
                let di = try dist.decode(r)
                guard di < 30 else { throw ZipError.corrupt("bad distance symbol") }
                let d = try Inflater.dbase[di] + r.bits(Inflater.dext[di])
                for _ in 0..<len { try emit(window[(wpos - d + 32768) & 32767], sink) }
            }
        }
    }
}
