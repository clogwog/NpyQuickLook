import Foundation

public struct RenderedPage {
    public var html: String
    /// PNG attachments keyed by name; the HTML refers to them through `imageURL(name)`.
    public var images: [String: Data]
}

public enum HTMLRenderer {
    public static var maxRows1D = 500
    public static var maxRows2D = 200
    public static var maxCols2D = 40
    public static var maxSlices = 6

    /// `imageURL` maps an attachment name to the src used in the page
    /// (Quick Look wants "cid:<name>", the CLI inlines data: URIs).
    public static func render(_ doc: NpyDocument, imageURL: (String, Data) -> String = { name, _ in "cid:\(name)" }) -> RenderedPage {
        var images: [String: Data] = [:]
        var body = ""

        let kind = doc.isArchive ? "\(doc.items.count) array\(doc.items.count == 1 ? "" : "s")" : "npy"
        body += "<header><h1>\(esc(doc.fileName))</h1><div class=sub>\(kind) · \(bytes(doc.fileSize))</div></header>"

        if let err = doc.error {
            body += "<div class=err>\(esc(String(describing: err)))</div>"
        }

        if doc.isArchive && doc.items.count > 1 {
            body += "<table class=summary><tr><th>name</th><th>dtype</th><th>shape</th><th>size</th></tr>"
            for (i, item) in doc.items.enumerated() {
                let link = "<a href=\"#a\(i)\">\(esc(item.name))</a>"
                switch item.result {
                case .success(let a):
                    body += "<tr><td>\(link)</td><td>\(esc(a.dtype.name))</td><td>\(a.header.shapeString)</td><td>\(bytes(a.nbytes))</td></tr>"
                case .failure(let e):
                    body += "<tr><td>\(link)</td><td colspan=3 class=errtxt>\(esc(String(describing: e)))</td></tr>"
                }
            }
            body += "</table>"
        }

        for (i, item) in doc.items.enumerated() {
            body += "<section id=a\(i)>"
            if doc.isArchive { body += "<h2>\(esc(item.name))</h2>" }
            switch item.result {
            case .failure(let e):
                body += "<div class=err>\(esc(String(describing: e)))</div>"
            case .success(let a):
                body += arraySection(a, item: item, index: i, images: &images, imageURL: imageURL)
            }
            body += "</section>"
        }

        let html = """
        <!doctype html><html><head><meta charset="utf-8"><style>\(css)</style></head><body>\(body)</body></html>
        """
        return RenderedPage(html: html, images: images)
    }

    static func arraySection(_ a: NpyArray, item: NpyDocument.Item, index: Int,
                             images: inout [String: Data], imageURL: (String, Data) -> String) -> String {
        var s = "<dl class=meta>"
        s += kv("dtype", esc(a.dtype.name) + (a.bigEndian ? " (big-endian)" : ""))
        s += kv("shape", a.header.shapeString)
        s += kv("elements", a.count.formatted(.number))
        s += kv("bytes", bytes(a.nbytes))
        if a.header.fortranOrder { s += kv("order", "Fortran") }
        if let stored = item.storedSize, item.compressed { s += kv("compressed", bytes(stored)) }
        s += kv("format", "v\(a.header.version)")
        s += "</dl>"

        if case .unsupported(let d) = a.dtype {
            s += "<div class=note>dtype <code>\(esc(d))</code> not supported for display (object / structured / datetime arrays).</div>"
            return s
        }
        if a.isTruncated {
            s += "<div class=note>Preview shows the first \(a.available.formatted(.number)) of \(a.count.formatted(.number)) elements (member larger than \(bytes(NpyDocument.maxInflateBytes)) uncompressed, or file truncated).</div>"
        }

        let st = a.stats()
        if let st {
            s += "<dl class=stats>"
            s += kv("min", num(st.min)) + kv("max", num(st.max)) + kv("mean", num(st.mean)) + kv("std", num(st.std))
            if st.nanCount > 0 { s += kv("NaN", st.nanCount.formatted(.number)) }
            s += "</dl>"
            if st.sampled < a.count {
                s += "<div class=note>Stats over the first \(st.sampled.formatted(.number)) elements.</div>"
            }
        }

        if let l = ImageRenderer.layout(a) {
            s += imageBlock(a, layout: l, index: index, stats: st, images: &images, imageURL: imageURL)
        }

        s += values(a)
        return s
    }

    // MARK: - images

    static func imageBlock(_ a: NpyArray, layout l: ImageRenderer.Layout, index: Int, stats: NpyStats?,
                           images: inout [String: Data], imageURL: (String, Data) -> String) -> String {
        // Scale small images up (pixelated) so they are visible; stack thumbnails are smaller.
        let target = l.isStack ? 192 : 384
        let factor = max(1, min(8, target / max(l.h, l.w)))
        let size = "width=\(l.w * factor) height=\(l.h * factor)"

        guard l.isStack else {
            guard let png = ImageRenderer.png(a, layout: l, frame: 0, stats: stats) else { return "" }
            let name = "img\(index).png"
            images[name] = png
            return "<figure><img src=\"\(imageURL(name, png))\" \(size)></figure>"
        }

        let shown = min(l.frames, ImageRenderer.maxFrames)
        var s = "<div class=frames>"
        for k in 0..<shown {
            guard let png = ImageRenderer.png(a, layout: l, frame: k, stats: stats) else { return "" }
            let name = String(format: "img%d_%02d.png", index, k)
            images[name] = png
            s += "<figure><img src=\"\(imageURL(name, png))\" \(size)><figcaption>[\(k)]</figcaption></figure>"
        }
        s += "</div>"
        if l.frames > shown {
            s += "<div class=note>… \((l.frames - shown).formatted(.number)) more frames not drawn</div>"
        }
        return s
    }

    // MARK: - value tables

    static func values(_ a: NpyArray) -> String {
        if a.count == 0 { return "<div class=note>empty array</div>" }
        switch a.ndim {
        case 0:
            return "<div class=scalar>\(esc(a.format(at: 0)))</div>"
        case 1:
            return table1D(a)
        default:
            let rows = a.header.shape[a.ndim - 2], cols = a.header.shape[a.ndim - 1]
            let sliceCount = a.count / max(1, rows * cols)
            if a.ndim == 2 { return table2D(a, offset: 0, rows: rows, cols: cols) }
            let lead = Array(a.header.shape.dropLast(2))
            var s = ""
            for k in 0..<min(sliceCount, maxSlices) {
                var idx = [Int](repeating: 0, count: lead.count)
                var rest = k
                for d in stride(from: lead.count - 1, through: 0, by: -1) { idx[d] = rest % lead[d]; rest /= lead[d] }
                let label = "[" + (idx.map(String.init) + [":", ":"]).joined(separator: ", ") + "]"
                s += "<h3>\(label)</h3>" + table2D(a, offset: k * rows * cols, rows: rows, cols: cols)
            }
            if sliceCount > maxSlices {
                s += "<div class=note>… \((sliceCount - maxSlices).formatted(.number)) more slices not shown</div>"
            }
            return s
        }
    }

    /// Indices to show along an axis of length n: head, nil (= ellipsis), tail.
    static func pick(_ n: Int, _ limit: Int) -> [Int?] {
        if n <= limit { return Array(0..<n) }
        let tail = max(1, limit / 10)
        return Array(0..<(limit - tail)) + [nil] + Array((n - tail)..<n)
    }

    static func table1D(_ a: NpyArray) -> String {
        var s = "<table class=vals><tr><th></th><th>value</th></tr>"
        for i in pick(a.count, maxRows1D) {
            if let i {
                s += "<tr><th>\(i)</th><td>\(esc(a.format(at: i)))</td></tr>"
            } else {
                s += "<tr><th>⋮</th><td>⋮</td></tr>"
            }
        }
        return s + "</table>"
    }

    static func table2D(_ a: NpyArray, offset: Int, rows: Int, cols: Int) -> String {
        let cs = pick(cols, maxCols2D)
        var s = "<div class=scroll><table class=vals><tr><th></th>"
        for c in cs { s += "<th>\(c.map(String.init) ?? "…")</th>" }
        s += "</tr>"
        for r in pick(rows, maxRows2D) {
            guard let r else {
                s += "<tr><th>⋮</th>" + String(repeating: "<td>⋮</td>", count: cs.count) + "</tr>"
                continue
            }
            s += "<tr><th>\(r)</th>"
            for c in cs {
                s += "<td>" + (c.map { esc(a.format(at: offset + r * cols + $0)) } ?? "…") + "</td>"
            }
            s += "</tr>"
        }
        return s + "</table></div>"
    }

    // MARK: - helpers

    static func kv(_ k: String, _ v: String) -> String { "<div><dt>\(k)</dt><dd>\(v)</dd></div>" }

    static func num(_ v: Double) -> String {
        if v.isNaN { return "nan" }
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return String(format: "%.6g", v)
    }

    static func bytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }

    static func esc(_ s: String) -> String {
        var o = ""
        o.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": o += "&amp;"
            case "<": o += "&lt;"
            case ">": o += "&gt;"
            case "\"": o += "&quot;"
            default: o.append(ch)
            }
        }
        return o
    }

    static let css = """
    :root{--bg:#fff;--fg:#1d1d1f;--mute:#6e6e73;--line:#e5e5ea;--head:#f5f5f7;--accent:#0066cc;--warn:#fff4e5;--warnfg:#8a5300;--err:#c62828}
    @media (prefers-color-scheme: dark){:root{--bg:#1e1e1e;--fg:#f2f2f7;--mute:#98989d;--line:#3a3a3c;--head:#2c2c2e;--accent:#4da3ff;--warn:#3a2e17;--warnfg:#f5c26b;--err:#ff6b6b}}
    *{box-sizing:border-box}
    body{margin:0;padding:20px 24px;background:var(--bg);color:var(--fg);font:13px -apple-system,BlinkMacSystemFont,sans-serif}
    header{margin-bottom:16px}
    h1{font-size:18px;margin:0;font-weight:600;word-break:break-all}
    h2{font-size:15px;margin:28px 0 8px;font-family:ui-monospace,Menlo,monospace}
    h3{font-size:12px;margin:14px 0 6px;font-family:ui-monospace,Menlo,monospace;color:var(--mute);font-weight:500}
    .sub{color:var(--mute);margin-top:2px}
    a{color:var(--accent);text-decoration:none}
    dl{display:flex;flex-wrap:wrap;gap:6px 22px;margin:8px 0}
    dl div{display:flex;gap:6px}
    dt{color:var(--mute)}
    dd{margin:0;font-family:ui-monospace,Menlo,monospace}
    .stats dd{font-weight:600}
    section{border-top:1px solid var(--line);padding-top:4px}
    header+section{border-top:0}
    table{border-collapse:collapse;font-family:ui-monospace,Menlo,monospace;font-size:12px}
    .summary{margin:8px 0 4px}
    .summary td,.summary th{text-align:left;padding:3px 14px 3px 0;border-bottom:1px solid var(--line)}
    .vals th{background:var(--head);color:var(--mute);font-weight:500;position:sticky;top:0}
    .vals td,.vals th{padding:2px 8px;border:1px solid var(--line);text-align:right;white-space:nowrap}
    .scroll{overflow:auto;max-width:100%}
    figure{margin:10px 0}
    .frames{display:flex;flex-wrap:wrap;gap:10px;margin:10px 0}
    .frames figure{margin:0}
    figcaption{font:11px ui-monospace,Menlo,monospace;color:var(--mute);text-align:center;margin-top:2px}
    img{image-rendering:pixelated;max-width:100%;height:auto;border:1px solid var(--line)}
    .scalar{font:20px ui-monospace,Menlo,monospace;margin:10px 0}
    .note{background:var(--warn);color:var(--warnfg);padding:6px 10px;border-radius:6px;margin:8px 0}
    .err,.errtxt{color:var(--err)}
    .err{font-family:ui-monospace,Menlo,monospace;margin:8px 0}
    """
}
