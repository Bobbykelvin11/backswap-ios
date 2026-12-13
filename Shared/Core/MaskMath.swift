import Foundation

/// Mask clean-up maths for the person cutout. Vision gives one 8-bit mask per frame (0 = background, 255 = person).
public enum MaskMath {
    /// Edge feather: Gaussian blur sigma in FULL-FRAME pixels for a 0...1 slider. 0 = hard edge (0.6 px anti-alias),
    /// 1 = very soft (about 1.2% of the short side, e.g. 13 px on 1080p).
    public static func featherSigma(slider: Double, frameShortSide: Int) -> Double {
        let s = min(max(slider, 0), 1)
        let maxSigma = max(2.0, Double(frameShortSide) * 0.012)
        return 0.6 + s * (maxSigma - 0.6)
    }

    /// Edge refine curve: a smoothstep that pushes the soft grey halo Vision leaves around hair/shoulders towards clean
    /// 0 / 255, without making a jagged edge. Returns 0...255.
    public static func refine(_ v: UInt8, low: Double = 0.18, high: Double = 0.82) -> UInt8 {
        let x = Double(v) / 255
        if x <= low { return 0 }
        if x >= high { return 255 }
        let t = (x - low) / (high - low)
        let y = t * t * (3 - 2 * t)
        return UInt8(max(0, min(255, (y * 255).rounded())))
    }

    /// 256-entry lookup table for refine (fast per-pixel use).
    public static func refineTable(low: Double = 0.18, high: Double = 0.82) -> [UInt8] {
        (0..<256).map { refine(UInt8($0), low: low, high: high) }
    }

    /// How strongly to follow the new frame for a 0...1 smoothing slider (higher smoothing = lower follow = less flicker).
    public static func baseFollow(smoothing: Double) -> Double {
        let s = min(max(smoothing, 0), 1)
        return 1 - 0.8 * s   // 1.0 (off) ... 0.2 (max)
    }

    /// Motion-adaptive follow amount for one pixel: small changes (flicker) are damped; big changes (real movement)
    /// pass through almost at once, so a moving arm doesn't leave a ghost trail.
    public static func follow(base: Double, difference: Int, motionThreshold: Int = 96) -> Double {
        let d = min(1, Double(abs(difference)) / Double(max(1, motionThreshold)))
        return base + (1 - base) * d * d
    }
}

/// Temporal smoothing between frames to stop the cutout edge flickering. Keeps the previous (smoothed) mask.
public struct MaskSmoother {
    public private(set) var previous: [UInt8] = []
    public private(set) var width = 0
    public private(set) var height = 0
    public var smoothing: Double
    public var refineEdges: Bool
    private let table: [UInt8]
    private var followTable: [UInt8] = []   // follow * 255 indexed by |difference|

    public init(smoothing: Double = 0.5, refineEdges: Bool = true) {
        self.smoothing = smoothing
        self.refineEdges = refineEdges
        self.table = MaskMath.refineTable()
        rebuildFollow()
    }

    public mutating func reset() { previous = []; width = 0; height = 0 }

    private mutating func rebuildFollow() {
        let base = MaskMath.baseFollow(smoothing: smoothing)
        followTable = (0..<256).map { UInt8(max(0, min(255, (MaskMath.follow(base: base, difference: $0) * 255).rounded()))) }
    }

    public mutating func setSmoothing(_ s: Double) { smoothing = s; rebuildFollow() }

    /// Smooths one mask in place (row-major, width*height bytes). The first frame (or a size change) is passed through.
    public mutating func process(_ mask: inout [UInt8], width w: Int, height h: Int) {
        guard mask.count >= w * h, w > 0, h > 0 else { return }
        if refineEdges { for i in 0..<(w * h) { mask[i] = table[Int(mask[i])] } }
        if previous.count != w * h || w != width || h != height {
            previous = Array(mask[0..<(w * h)]); width = w; height = h
            return
        }
        previous.withUnsafeMutableBufferPointer { prev in
            mask.withUnsafeMutableBufferPointer { cur in
                followTable.withUnsafeBufferPointer { ft in
                    for i in 0..<(w * h) {
                        let p = Int(prev[i]), c = Int(cur[i])
                        let d = c - p
                        let f = Int(ft[d < 0 ? -d : d])
                        let v = p + (d * f + (d >= 0 ? 127 : -127)) / 255
                        let out = UInt8(max(0, min(255, v)))
                        cur[i] = out
                        prev[i] = out
                    }
                }
            }
        }
    }
}
