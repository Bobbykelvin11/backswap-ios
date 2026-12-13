import Foundation

public enum VideoMath {
    /// EXIF-style orientation (CGImagePropertyOrientation raw value) for a video track's preferredTransform (a, b, c, d).
    /// 1 up, 2 upMirrored, 3 down, 4 downMirrored, 5 leftMirrored, 6 right, 7 rightMirrored, 8 left.
    public static func orientation(a: Double, b: Double, c: Double, d: Double) -> UInt32 {
        func r(_ v: Double) -> Int { Int(v.rounded()) }
        switch (r(a), r(b), r(c), r(d)) {
        case (1, 0, 0, 1): return 1
        case (-1, 0, 0, 1): return 2
        case (-1, 0, 0, -1): return 3
        case (1, 0, 0, -1): return 4
        case (0, 1, -1, 0): return 6     // portrait (recorded holding the phone upright)
        case (0, -1, 1, 0): return 8     // portrait upside down
        case (0, 1, 1, 0): return 5
        case (0, -1, -1, 0): return 7
        default: return 1
        }
    }

    /// True when the orientation swaps width and height.
    public static func swapsSides(_ orientation: UInt32) -> Bool { (5...8).contains(orientation) }

    /// High-quality bitrate (bits/s) for the chosen codec: about 12 Mbps H.264 / 8 Mbps HEVC for 1080x1920 at 30 fps.
    public static func bitrate(width: Int, height: Int, fps: Double, hevc: Bool) -> Int {
        let f = min(max(fps.isFinite && fps > 0 ? fps : 30, 15), 120)
        let pixelsPerSecond = Double(width * height) * f
        let bitsPerPixel = hevc ? 0.13 : 0.20
        let v = pixelsPerSecond * bitsPerPixel
        return Int(min(max(v, 3_000_000), 80_000_000))
    }

    /// Background blur radius in canvas pixels for a 0...1 strength slider.
    public static func blurRadius(strength: Double, canvasShortSide: Int) -> Double {
        let s = min(max(strength, 0), 1)
        return Double(canvasShortSide) * (0.004 + 0.05 * s)
    }

    /// Seconds remaining, from progress so far.
    public static func eta(elapsed: Double, progress: Double) -> Double? {
        guard progress > 0.02, progress < 1, elapsed > 1 else { return nil }
        return elapsed / progress * (1 - progress)
    }

    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.isFinite ? seconds.rounded(.down) : 0))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// "Match subject colour": nudges the person's colours towards the new background's mood (gentle, never a full recolour).
public enum ToneMatch {
    public struct Gains: Equatable { public var r: Double; public var g: Double; public var b: Double; public var exposure: Double }

    /// subject / background: average colours (0...1). strength 0...1 (default 0.35 is a gentle match).
    public static func gains(subject s: RGBColor, background bg: RGBColor, strength: Double = 0.35) -> Gains {
        let k = min(max(strength, 0), 1)
        let sl = max(0.02, s.luminance), bl = max(0.02, bg.luminance)
        // Exposure (in stops) towards the background brightness, limited to +/- 0.5 stop.
        let ev = min(max(log2(bl / sl) * k, -0.5), 0.5)
        // Colour cast: compare chroma (colour divided by its own luminance) and move part of the way.
        func ch(_ v: Double, _ l: Double) -> Double { max(0.02, v) / l }
        func g(_ sv: Double, _ bv: Double) -> Double {
            let ratio = ch(bv, bl) / ch(sv, sl)
            return min(max(1 + (ratio - 1) * k * 0.6, 0.85), 1.15)
        }
        return Gains(r: g(s.r, bg.r), g: g(s.g, bg.g), b: g(s.b, bg.b), exposure: ev)
    }

    /// Smooths gains over time so the person's colour doesn't pulse.
    public static func blend(_ old: Gains, _ new: Gains, amount: Double) -> Gains {
        let a = min(max(amount, 0), 1)
        func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * a }
        return Gains(r: m(old.r, new.r), g: m(old.g, new.g), b: m(old.b, new.b), exposure: m(old.exposure, new.exposure))
    }

    public static let identity = Gains(r: 1, g: 1, b: 1, exposure: 0)
}
