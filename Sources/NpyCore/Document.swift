import Foundation

/// A loaded .npy or .npz file: one or more named arrays (or per-array errors).
public struct NpyDocument {
    public struct Item {
        public let name: String
        public let result: Result<NpyArray, Error>
        /// For npz members: stored/compressed byte sizes.
        public var storedSize: Int?
        public var compressed = false
    }

    public let fileName: String
    public let fileSize: Int
    public let isArchive: Bool
    public var items: [Item]
    public var error: Error?

    /// Largest member decompressed for a preview; bigger ones are shown truncated.
    public static let maxInflateBytes = 128 << 20

    public static func load(url: URL) -> NpyDocument {
        do {
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            return load(data: data, fileName: url.lastPathComponent)
        } catch {
            return NpyDocument(fileName: url.lastPathComponent, fileSize: 0, isArchive: false, items: [], error: error)
        }
    }

    public static func load(data: Data, fileName: String) -> NpyDocument {
        if NpzReader.isZip(data) {
            var doc = NpyDocument(fileName: fileName, fileSize: data.count, isArchive: true, items: [])
            do {
                for entry in try NpzReader.entries(data) {
                    let name = entry.name.hasSuffix(".npy") ? String(entry.name.dropLast(4)) : entry.name
                    let result = Result { try NpyParser.parse(entry.data(maxBytes: maxInflateBytes)) }
                    doc.items.append(Item(name: name, result: result, storedSize: entry.compressedSize,
                                          compressed: entry.method != 0))
                }
            } catch {
                doc.error = error
            }
            return doc
        }
        let base = (fileName as NSString).deletingPathExtension
        return NpyDocument(fileName: fileName, fileSize: data.count, isArchive: false,
                           items: [Item(name: base, result: Result { try NpyParser.parse(data) })])
    }
}
