import Foundation
import Compression

/// Minimal ZIP reader (stored + deflate), enough for .jar files and resource packs.
final class ZipReader {
    struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let size: Int
        let localOffset: Int
    }

    private let data: Data
    private(set) var entries: [String: Entry] = [:]

    enum ZipError: Error { case notZip, corrupt, unsupported }

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        try readDirectory()
    }

    private func u16(_ o: Int) -> Int { Int(data[data.startIndex + o]) | Int(data[data.startIndex + o + 1]) << 8 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    private func readDirectory() throws {
        let n = data.count
        guard n >= 22 else { throw ZipError.notZip }
        var eocd = -1
        var i = n - 22
        let stop = max(0, n - 22 - 65_535)
        while i >= stop {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notZip }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        for _ in 0..<count {
            guard p + 46 <= n, u32(p) == 0x0201_4b50 else { throw ZipError.corrupt }
            let method = u16(p + 10)
            let csize = u32(p + 20), usize = u32(p + 24)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let local = u32(p + 42)
            guard p + 46 + nameLen <= n else { throw ZipError.corrupt }
            let nameData = data.subdata(in: (data.startIndex + p + 46)..<(data.startIndex + p + 46 + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(name: name, method: method, compressedSize: csize, size: usize, localOffset: local)
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    func read(_ name: String) throws -> Data? {
        guard let e = entries[name] else { return nil }
        let lo = e.localOffset
        guard lo + 30 <= data.count, u32(lo) == 0x0403_4b50 else { throw ZipError.corrupt }
        let start = lo + 30 + u16(lo + 26) + u16(lo + 28)
        guard start + e.compressedSize <= data.count else { throw ZipError.corrupt }
        let src = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + e.compressedSize))
        switch e.method {
        case 0: return src
        case 8:
            if e.size == 0 { return Data() }
            guard e.compressedSize > 0 else { throw ZipError.corrupt }
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                src.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              s.bindMemory(to: UInt8.self).baseAddress!, e.compressedSize,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.size else { throw ZipError.corrupt }
            return out
        default:
            throw ZipError.unsupported
        }
    }
}
