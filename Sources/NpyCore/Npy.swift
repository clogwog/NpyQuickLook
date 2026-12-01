import Foundation

public enum NpyError: Error, CustomStringConvertible {
    case notNpy
    case badHeader(String)
    case badZip(String)
    case inflate(String)

    public var description: String {
        switch self {
        case .notNpy: return "not a .npy file (missing \\x93NUMPY magic)"
        case .badHeader(let s): return "bad .npy header: \(s)"
        case .badZip(let s): return "bad .npz archive: \(s)"
        case .inflate(let s): return "decompression failed: \(s)"
        }
    }
}

/// Element type of an array. Byte order lives on `NpyArray.bigEndian`.
public enum NpyDType: Equatable {
    case bool
    case int(bytes: Int, signed: Bool)
    case float(bytes: Int)
    case complex(bytes: Int)
    case bytes(Int)        // 'S' fixed-width byte strings
    case unicode(Int)      // 'U' fixed-width UTF-32 strings, n characters
    case unsupported(String)

    public var itemSize: Int {
        switch self {
        case .bool: return 1
        case .int(let b, _), .float(let b), .complex(let b): return b
        case .bytes(let n): return n
        case .unicode(let n): return n * 4
        case .unsupported: return 0
        }
    }

    public var name: String {
        switch self {
        case .bool: return "bool"
        case .int(let b, let s): return (s ? "int" : "uint") + "\(b * 8)"
        case .float(let b): return "float\(b * 8)"
        case .complex(let b): return "complex\(b * 8)"
        case .bytes(let n): return "|S\(n)"
        case .unicode(let n): return "<U\(n)"
        case .unsupported(let d): return d
        }
    }

    public var isNumeric: Bool {
        switch self {
        case .bool, .int, .float: return true
        default: return false
        }
    }

    /// Parse a numpy simple descr such as "<f4", "|u1", ">i8", "<U5", "|S3".
    static func parse(_ descr: String) -> (NpyDType, bigEndian: Bool) {
        var chars = Array(descr)
        var big = false
        if let first = chars.first, "<>|=".contains(first) {
            big = first == ">"
            chars.removeFirst()
        }
        guard let kind = chars.first, let size = Int(String(chars.dropFirst())) else {
            return (.unsupported(descr), false)
        }
        switch (kind, size) {
        case ("b", 1): return (.bool, big)
        case ("i", 1), ("i", 2), ("i", 4), ("i", 8): return (.int(bytes: size, signed: true), big)
        case ("u", 1), ("u", 2), ("u", 4), ("u", 8): return (.int(bytes: size, signed: false), big)
        case ("f", 2), ("f", 4), ("f", 8): return (.float(bytes: size), big)
        case ("c", 8), ("c", 16): return (.complex(bytes: size), big)
        case ("S", _), ("a", _): return (.bytes(size), big)
        case ("U", _): return (.unicode(size), big)
        default: return (.unsupported(descr), big)
        }
    }
}

public struct NpyHeader {
    public var version: Int
    /// descr as numpy wrote it (python repr for structured dtypes).
    public var descr: String
    public var fortranOrder: Bool
    public var shape: [Int]

    public var shapeString: String {
        shape.count == 1 ? "(\(shape[0]),)" : "(" + shape.map(String.init).joined(separator: ", ") + ")"
    }
}

public struct NpyStats {
    public var min: Double
    public var max: Double
    public var mean: Double
    public var std: Double
    public var nanCount: Int
    /// Number of elements the stats were computed over.
    public var sampled: Int
}

public struct NpyArray {
    public let header: NpyHeader
    public let dtype: NpyDType
    public let bigEndian: Bool
    /// Raw element bytes (may be shorter than count*itemSize when truncated).
    public let payload: Data

    public var count: Int { header.shape.reduce(1, *) }
    public var ndim: Int { header.shape.count }
    public var nbytes: Int { count * dtype.itemSize }

    /// Elements actually present in `payload` (less than `count` for partial reads).
    public var available: Int {
        let size = dtype.itemSize
        guard size > 0 else { return 0 }
        return min(count, payload.count / size)
    }
    public var isTruncated: Bool { available < count }

    /// Map a logical (C-order) flat index to the element index in memory.
    func memoryIndex(_ i: Int) -> Int {
        guard header.fortranOrder, ndim > 1 else { return i }
        var rest = i
        var idx = [Int](repeating: 0, count: ndim)
        for k in stride(from: ndim - 1, through: 0, by: -1) {
            idx[k] = rest % header.shape[k]
            rest /= header.shape[k]
        }
        var m = 0, stride = 1
        for k in 0..<ndim {
            m += idx[k] * stride
            stride *= header.shape[k]
        }
        return m
    }

    func withRaw<R>(_ body: (UnsafeRawBufferPointer) -> R) -> R {
        payload.withUnsafeBytes(body)
    }

    /// Numeric value of logical element `i` (real part for complex), nil if not numeric or missing.
    public func double(at i: Int) -> Double? {
        guard i >= 0, i < count else { return nil }
        let m = memoryIndex(i)
        guard m < available else { return nil }
        return withRaw { Self.decodeDouble($0, offset: m * dtype.itemSize, dtype: dtype, big: bigEndian) }
    }

    /// numpy-ish text for logical element `i`.
    public func format(at i: Int) -> String {
        guard i >= 0, i < count else { return "" }
        let m = memoryIndex(i)
        guard m < available else { return "…" }
        let off = m * dtype.itemSize
        return withRaw { raw -> String in
            switch dtype {
            case .bool:
                return raw[off] != 0 ? "True" : "False"
            case .int(let b, let signed):
                let u = Self.loadUInt(raw, offset: off, bytes: b, big: bigEndian)
                if signed {
                    let shift = UInt64(64 - b * 8)
                    return String(Int64(bitPattern: u << shift) >> Int64(shift))
                }
                return String(u)
            case .float(let b):
                let v = Self.decodeDouble(raw, offset: off, dtype: dtype, big: bigEndian) ?? .nan
                return Self.formatFloat(v, single: b <= 4)
            case .complex(let b):
                let half = b / 2
                let re = Self.decodeFloat(raw, offset: off, bytes: half, big: bigEndian)
                let im = Self.decodeFloat(raw, offset: off + half, bytes: half, big: bigEndian)
                let single = half == 4
                let sign = (im < 0 || (im == 0 && im.sign == .minus)) ? "-" : "+"
                return Self.formatFloat(re, single: single) + sign + Self.formatFloat(abs(im), single: single) + "j"
            case .bytes(let n):
                var bytes = Array(raw[off..<(off + n)])
                while bytes.last == 0 { bytes.removeLast() }
                let body = bytes.map { b -> String in
                    if b == 0x27 { return "\\'" }
                    if b == 0x5C { return "\\\\" }
                    if b >= 0x20 && b < 0x7F { return String(UnicodeScalar(b)) }
                    return String(format: "\\x%02x", b)
                }.joined()
                return "b'\(body)'"
            case .unicode(let n):
                var s = String.UnicodeScalarView()
                for k in 0..<n {
                    let cp = UInt32(truncatingIfNeeded: Self.loadUInt(raw, offset: off + k * 4, bytes: 4, big: bigEndian))
                    if cp == 0 { break }
                    s.append(UnicodeScalar(cp) ?? "\u{FFFD}")
                }
                return "'\(String(s))'"
            case .unsupported:
                return "?"
            }
        }
    }

    /// min/max/mean/std over numeric elements, NaNs counted and skipped.
    public func stats(limit: Int = 16_000_000) -> NpyStats? {
        guard dtype.isNumeric else { return nil }
        let n = min(available, limit)
        guard n > 0 else { return nil }
        let size = dtype.itemSize
        return withRaw { raw -> NpyStats? in
            var lo = Double.infinity, hi = -Double.infinity
            var mean = 0.0, m2 = 0.0
            var seen = 0, nans = 0
            // Stats are order-independent, so walk memory directly.
            for m in 0..<n {
                guard let v = Self.decodeDouble(raw, offset: m * size, dtype: dtype, big: bigEndian) else { continue }
                if v.isNaN { nans += 1; continue }
                seen += 1
                if v < lo { lo = v }
                if v > hi { hi = v }
                let d = v - mean
                mean += d / Double(seen)
                m2 += d * (v - mean)
            }
            if seen == 0 {
                return NpyStats(min: .nan, max: .nan, mean: .nan, std: .nan, nanCount: nans, sampled: n)
            }
            return NpyStats(min: lo, max: hi, mean: mean, std: (m2 / Double(seen)).squareRoot(), nanCount: nans, sampled: n)
        }
    }

    // MARK: - decoding helpers

    static func loadUInt(_ raw: UnsafeRawBufferPointer, offset: Int, bytes: Int, big: Bool) -> UInt64 {
        var v: UInt64 = 0
        if big {
            for k in 0..<bytes { v = (v << 8) | UInt64(raw[offset + k]) }
        } else {
            for k in stride(from: bytes - 1, through: 0, by: -1) { v = (v << 8) | UInt64(raw[offset + k]) }
        }
        return v
    }

    static func decodeFloat(_ raw: UnsafeRawBufferPointer, offset: Int, bytes: Int, big: Bool) -> Double {
        let u = loadUInt(raw, offset: offset, bytes: bytes, big: big)
        switch bytes {
        case 2: return halfToDouble(UInt16(truncatingIfNeeded: u))
        case 4: return Double(Float(bitPattern: UInt32(truncatingIfNeeded: u)))
        default: return Double(bitPattern: u)
        }
    }

    static func decodeDouble(_ raw: UnsafeRawBufferPointer, offset: Int, dtype: NpyDType, big: Bool) -> Double? {
        switch dtype {
        case .bool: return raw[offset] != 0 ? 1 : 0
        case .int(let b, let signed):
            let u = loadUInt(raw, offset: offset, bytes: b, big: big)
            if signed {
                let shift = UInt64(64 - b * 8)
                return Double(Int64(bitPattern: u << shift) >> Int64(shift))
            }
            return Double(u)
        case .float(let b): return decodeFloat(raw, offset: offset, bytes: b, big: big)
        case .complex(let b): return decodeFloat(raw, offset: offset, bytes: b / 2, big: big)
        default: return nil
        }
    }

    /// IEEE 754 binary16 -> Double, done by hand so it also builds for x86_64.
    static func halfToDouble(_ h: UInt16) -> Double {
        let sign = (h & 0x8000) != 0 ? -1.0 : 1.0
        let exp = Int((h >> 10) & 0x1F)
        let frac = Double(h & 0x3FF)
        switch exp {
        case 0: return sign * frac * pow(2, -24)
        case 31: return frac == 0 ? sign * .infinity : .nan
        default: return sign * (1 + frac / 1024) * pow(2, Double(exp - 15))
        }
    }

    static func formatFloat(_ v: Double, single: Bool) -> String {
        if v.isNaN { return "nan" }
        if v.isInfinite { return v < 0 ? "-inf" : "inf" }
        var s = single ? Float(v).description : v.description
        if s.hasSuffix(".0") { s.removeLast(2) }
        return s
    }
}

public enum NpyParser {
    static let magic: [UInt8] = [0x93, 0x4E, 0x55, 0x4D, 0x50, 0x59] // \x93NUMPY

    public static func isNpy(_ data: Data) -> Bool {
        data.count >= 6 && Array(data.prefix(6)) == magic
    }

    public static func parse(_ data: Data) throws -> NpyArray {
        guard isNpy(data), data.count >= 10 else { throw NpyError.notNpy }
        let base = data.startIndex
        let major = Int(data[base + 6])
        let headerLen: Int, headerStart: Int
        switch major {
        case 1:
            headerLen = Int(data[base + 8]) | Int(data[base + 9]) << 8
            headerStart = 10
        case 2, 3:
            guard data.count >= 12 else { throw NpyError.badHeader("short file") }
            headerLen = (0..<4).reduce(0) { $0 | Int(data[base + 8 + $1]) << (8 * $1) }
            headerStart = 12
        default:
            throw NpyError.badHeader("unknown format version \(major)")
        }
        guard data.count >= headerStart + headerLen else { throw NpyError.badHeader("header runs past end of file") }
        let headerBytes = data[(base + headerStart)..<(base + headerStart + headerLen)]
        guard let text = String(data: headerBytes, encoding: major == 3 ? .utf8 : .isoLatin1) else {
            throw NpyError.badHeader("undecodable header text")
        }
        guard case .dict(let items) = try PyLiteral.parse(text) else {
            throw NpyError.badHeader("header is not a dict")
        }
        let dict = Dictionary(items, uniquingKeysWith: { a, _ in a })

        guard let descrValue = dict["descr"] else { throw NpyError.badHeader("missing 'descr'") }
        let descr: String, dtype: NpyDType, big: Bool
        if case .str(let s) = descrValue {
            descr = s
            (dtype, big) = NpyDType.parse(s)
        } else {
            descr = descrValue.repr
            dtype = .unsupported("structured " + descr)
            big = false
        }

        var fortran = false
        if case .bool(let b)? = dict["fortran_order"] { fortran = b }

        guard case .tuple(let dims)? = dict["shape"] else { throw NpyError.badHeader("missing 'shape'") }
        let shape = try dims.map { v -> Int in
            guard case .int(let n) = v, n >= 0 else { throw NpyError.badHeader("bad shape entry \(v.repr)") }
            return n
        }

        let payloadStart = base + headerStart + headerLen
        return NpyArray(
            header: NpyHeader(version: major, descr: descr, fortranOrder: fortran, shape: shape),
            dtype: dtype,
            bigEndian: big,
            payload: data[payloadStart..<data.endIndex]
        )
    }
}

/// Just enough of a Python literal parser for npy headers.
indirect enum PyLiteral {
    case str(String), int(Int), bool(Bool), none
    case tuple([PyLiteral]), list([PyLiteral]), dict([(String, PyLiteral)])

    var repr: String {
        switch self {
        case .str(let s): return "'\(s)'"
        case .int(let n): return String(n)
        case .bool(let b): return b ? "True" : "False"
        case .none: return "None"
        case .tuple(let a): return "(" + a.map(\.repr).joined(separator: ", ") + (a.count == 1 ? ",)" : ")")
        case .list(let a): return "[" + a.map(\.repr).joined(separator: ", ") + "]"
        case .dict(let d): return "{" + d.map { "'\($0.0)': \($0.1.repr)" }.joined(separator: ", ") + "}"
        }
    }

    static func parse(_ text: String) throws -> PyLiteral {
        var p = Parser(chars: Array(text))
        return try p.value()
    }

    struct Parser {
        let chars: [Character]
        var i = 0

        mutating func skipWS() { while i < chars.count, chars[i].isWhitespace { i += 1 } }

        mutating func value() throws -> PyLiteral {
            skipWS()
            guard i < chars.count else { throw NpyError.badHeader("unexpected end") }
            let c = chars[i]
            switch c {
            case "{":
                i += 1
                var items: [(String, PyLiteral)] = []
                while true {
                    skipWS()
                    if i < chars.count, chars[i] == "}" { i += 1; return .dict(items) }
                    guard case .str(let key) = try value() else { throw NpyError.badHeader("non-string dict key") }
                    skipWS()
                    guard i < chars.count, chars[i] == ":" else { throw NpyError.badHeader("expected ':'") }
                    i += 1
                    items.append((key, try value()))
                    try separator(close: "}")
                }
            case "(", "[":
                let close: Character = c == "(" ? ")" : "]"
                i += 1
                var elems: [PyLiteral] = []
                while true {
                    skipWS()
                    if i < chars.count, chars[i] == close {
                        i += 1
                        return c == "(" ? .tuple(elems) : .list(elems)
                    }
                    elems.append(try value())
                    try separator(close: close)
                }
            case "'", "\"":
                i += 1
                var s = ""
                while i < chars.count, chars[i] != c {
                    if chars[i] == "\\", i + 1 < chars.count { i += 1 }
                    s.append(chars[i])
                    i += 1
                }
                guard i < chars.count else { throw NpyError.badHeader("unterminated string") }
                i += 1
                return .str(s)
            default:
                var word = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "-" || chars[i] == "_" {
                    word.append(chars[i]); i += 1
                }
                if word.hasSuffix("L") { word.removeLast() } // python 2 longs
                switch word {
                case "True": return .bool(true)
                case "False": return .bool(false)
                case "None": return .none
                default:
                    guard let n = Int(word) else { throw NpyError.badHeader("unexpected token '\(word.isEmpty ? String(c) : word)'") }
                    return .int(n)
                }
            }
        }

        mutating func separator(close: Character) throws {
            skipWS()
            guard i < chars.count else { throw NpyError.badHeader("unexpected end") }
            if chars[i] == "," { i += 1; return }
            if chars[i] == close { return }
            throw NpyError.badHeader("expected ',' or '\(close)'")
        }
    }
}
