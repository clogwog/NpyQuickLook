import CoreGraphics
import Foundation
import ImageIO

/// Renders image-like arrays (HxW, HxWx1/3/4) to PNG.
enum ImageRenderer {
    static let minSide = 16
    static let maxSide = 4096

    /// Short description of how the array would be drawn, or nil if it does not look like an image.
    static func layout(_ a: NpyArray) -> (h: Int, w: Int, c: Int)? {
        guard a.dtype.isNumeric, !a.isTruncated else { return nil }
        let s = a.header.shape
        let hw: (Int, Int, Int)
        switch s.count {
        case 2: hw = (s[0], s[1], 1)
        case 3 where [1, 3, 4].contains(s[2]): hw = (s[0], s[1], s[2])
        default: return nil
        }
        guard hw.0 >= minSide, hw.1 >= minSide, hw.0 <= maxSide, hw.1 <= maxSide else { return nil }
        return hw
    }

    static func png(_ a: NpyArray, stats: NpyStats?) -> Data? {
        guard let (h, w, c) = layout(a) else { return nil }
        // uint8 is drawn as-is; floats already in [0,1] are scaled by 255; anything else is min/max stretched.
        var lo = 0.0, scale = 1.0
        let isU8: Bool = { if case .int(1, false) = a.dtype { return true }; return false }()
        if !isU8 {
            guard let st = stats, st.min.isFinite, st.max.isFinite else { return nil }
            if case .float = a.dtype, st.min >= 0, st.max <= 1 {
                scale = 255
            } else {
                lo = st.min
                scale = st.max > st.min ? 255 / (st.max - st.min) : 0
            }
        }
        let outC = c == 1 ? 1 : 4
        var pixels = [UInt8](repeating: 255, count: h * w * outC)
        for y in 0..<h {
            for x in 0..<w {
                for k in 0..<c {
                    let v = a.double(at: (y * w + x) * c + k) ?? 0
                    let b = v.isNaN ? 0 : UInt8(max(0, min(255, ((v - lo) * scale).rounded())))
                    pixels[(y * w + x) * outC + k] = b
                }
                if c == 3 { pixels[(y * w + x) * outC + 3] = 255 }
            }
        }
        let space = outC == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha: CGImageAlphaInfo = outC == 1 ? .none : (c == 4 ? .last : .noneSkipLast)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8 * outC,
                                  bytesPerRow: w * outC, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}
