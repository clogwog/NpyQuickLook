import Compression
import Foundation

/// One member of a .npz (zip) archive.
public struct NpzEntry {
    public let name: String
    public let method: UInt16          // 0 = stored, 8 = deflate
    public let compressedSize: Int
    public let uncompressedSize: Int
    let archive: Data
    let localHeaderOffset: Int

    /// Member bytes; stops after `maxBytes` of output (so large compressed members can be previewed).
    public func data(maxBytes: Int = .max) throws -> Data {
        let a = archive, base = a.startIndex
        let lh = base + localHeaderOffset
        guard lh + 30 <= a.endIndex, a.u32(lh) == 0x0403_4B50 else { throw NpyError.badZip("bad local header for \(name)") }
        let start = lh + 30 + Int(a.u16(lh + 26)) + Int(a.u16(lh + 28))
        guard start + compressedSize <= a.endIndex else { throw NpyError.badZip("\(name) runs past end of file") }
        let raw = a[start..<(start + compressedSize)]
        switch method {
        case 0:
            return raw.prefix(maxBytes)
        case 8:
            return try Inflate.raw(raw, maxBytes: min(maxBytes, uncompressedSize))
        default:
            throw NpyError.badZip("compression method \(method) not supported")
        }
    }
}

public enum NpzReader {
    public static func isZip(_ data: Data) -> Bool {
        data.count >= 4 && data.u32(data.startIndex) == 0x0403_4B50
    }

    public static func entries(_ data: Data) throws -> [NpzEntry] {
        let base = data.startIndex
        guard data.count >= 22 else { throw NpyError.badZip("too short") }

        // End of central directory record: scan back over a possible comment.
        var eocd = -1
        let lowest = max(0, data.count - 22 - 65_535)
        var p = data.count - 22
        while p >= lowest {
            if data.u32(base + p) == 0x0605_4B50 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw NpyError.badZip("no end-of-central-directory record") }

        var count = Int(data.u16(base + eocd + 10))
        var cdOffset = Int(data.u32(base + eocd + 16))

        // ZIP64 end of central directory, via its locator just before the EOCD.
        if (count == 0xFFFF || cdOffset == 0xFFFF_FFFF), eocd >= 20, data.u32(base + eocd - 20) == 0x0706_4B50 {
            let z = Int(data.u64(base + eocd - 20 + 8))
            guard z + 56 <= data.count, data.u32(base + z) == 0x0606_4B50 else { throw NpyError.badZip("bad zip64 record") }
            count = Int(data.u64(base + z + 32))
            cdOffset = Int(data.u64(base + z + 48))
        }

        var out: [NpzEntry] = []
        var q = cdOffset
        for _ in 0..<count {
            guard q + 46 <= data.count, data.u32(base + q) == 0x0201_4B50 else { throw NpyError.badZip("bad central directory entry") }
            let method = data.u16(base + q + 10)
            var comp = Int(data.u32(base + q + 20))
            var uncomp = Int(data.u32(base + q + 24))
            let nameLen = Int(data.u16(base + q + 28))
            let extraLen = Int(data.u16(base + q + 30))
            let commentLen = Int(data.u16(base + q + 32))
            var offset = Int(data.u32(base + q + 42))
            let nameStart = base + q + 46
            guard nameStart + nameLen + extraLen <= data.endIndex else { throw NpyError.badZip("truncated central directory") }
            let name = String(decoding: data[nameStart..<(nameStart + nameLen)], as: UTF8.self)

            // ZIP64 extended info: only the fields that overflowed are present, in this order.
            var e = nameStart + nameLen
            let extraEnd = e + extraLen
            while e + 4 <= extraEnd {
                let id = data.u16(e), size = Int(data.u16(e + 2))
                if id == 0x0001 {
                    var f = e + 4
                    if uncomp == 0xFFFF_FFFF, f + 8 <= e + 4 + size { uncomp = Int(data.u64(f)); f += 8 }
                    if comp == 0xFFFF_FFFF, f + 8 <= e + 4 + size { comp = Int(data.u64(f)); f += 8 }
                    if offset == 0xFFFF_FFFF, f + 8 <= e + 4 + size { offset = Int(data.u64(f)) }
                }
                e += 4 + size
            }

            if !name.hasSuffix("/") {
                out.append(NpzEntry(name: name, method: method, compressedSize: comp, uncompressedSize: uncomp,
                                    archive: data, localHeaderOffset: offset))
            }
            q += 46 + nameLen + extraLen + commentLen
        }
        return out
    }
}

enum Inflate {
    /// Raw DEFLATE (zip method 8) decode, stopping once `maxBytes` are produced.
    static func raw(_ input: Data, maxBytes: Int) throws -> Data {
        guard maxBytes > 0 else { return Data() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }
        guard compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw NpyError.inflate("init")
        }
        defer { compression_stream_destroy(streamPtr) }

        let chunk = 1 << 20
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var out = Data()
        out.reserveCapacity(min(maxBytes, 64 << 20))

        return try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Data in
            streamPtr.pointee.src_ptr = src.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(buffer)
            streamPtr.pointee.src_size = src.count
            while out.count < maxBytes {
                streamPtr.pointee.dst_ptr = buffer
                streamPtr.pointee.dst_size = chunk
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - streamPtr.pointee.dst_size
                out.append(buffer, count: min(produced, maxBytes - out.count))
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && streamPtr.pointee.src_size == 0 { return out } // truncated input
                case COMPRESSION_STATUS_END:
                    return out
                default:
                    throw NpyError.inflate("corrupt deflate stream")
                }
            }
            return out
        }
    }
}

extension Data {
    func u16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[i + $1]) << (8 * UInt32($1)) } }
    func u64(_ i: Int) -> UInt64 { (0..<8).reduce(UInt64(0)) { $0 | UInt64(self[i + $1]) << (8 * UInt64($1)) } }
}
