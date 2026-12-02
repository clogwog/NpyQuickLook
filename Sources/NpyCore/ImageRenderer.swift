import CoreGraphics
import Foundation
import ImageIO

/// Renders image-like arrays to PNG: single images (HxW, HxWx1/3/4) and
/// stacks of frames (NxHxW, NxHxWx1/3/4).
enum ImageRenderer {
    static let minSide = 16
    static let maxSide = 4096
    static let maxFrames = 16

    struct Layout: Equatable {
        var frames: Int   // 1 for a single image
        var h: Int
        var w: Int
        var c: Int        // 1, 3 or 4
        var isStack: Bool
    }

    /// How the array would be drawn, or nil if it does not look like an image.
    static func layout(_ a: NpyArray) -> Layout? {
        guard a.dtype.isNumeric, !a.isTruncated else { return nil }
        let s = a.header.shape
        let channels: Set<Int> = [1, 3, 4]
        let l: Layout
        switch s.count {
        case 2:
            l = Layout(frames: 1, h: s[0], w: s[1], c: 1, isStack: false)
        case 3 where channels.contains(s[2]) && fits(s[0], s[1]):
            // A trailing 1/3/4 reads as channels, so (16, 24, 3) is one RGB image.
            l = Layout(frames: 1, h: s[0], w: s[1], c: s[2], isStack: false)
        case 3:
            l = Layout(frames: s[0], h: s[1], w: s[2], c: 1, isStack: true)
        case 4 where channels.contains(s[3]):
            l = Layout(frames: s[0], h: s[1], w: s[2], c: s[3], isStack: true)
        default:
            return nil
        }
        guard l.frames > 0, fits(l.h, l.w) else { return nil }
        return l
    }

    static func fits(_ h: Int, _ w: Int) -> Bool {
        h >= minSide && w >= minSide && h <= maxSide && w <= maxSide
    }

    /// PNG of one frame (frame 0 for a single image). Non-uint8 data is mapped through
    /// the array-wide `stats`, so all frames of a stack share one brightness range.
    static func png(_ a: NpyArray, layout l: Layout, frame: Int, stats: NpyStats?) -> Data? {
        let (h, w, c) = (l.h, l.w, l.c)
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
        let base = frame * h * w * c
        let outC = c == 1 ? 1 : 4
        var pixels = [UInt8](repeating: 255, count: h * w * outC)
        for y in 0..<h {
            for x in 0..<w {
                for k in 0..<c {
                    let v = a.double(at: base + (y * w + x) * c + k) ?? 0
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
