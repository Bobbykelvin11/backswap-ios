import Foundation

/// Maps the output video's time to a time in the background video (looped, starting at a trim point).
public enum BackgroundTiming {
    /// The usable stretch of the background video.
    public static func window(duration: Double, trimStart: Double, trimEnd: Double?) -> (start: Double, length: Double) {
        let d = max(0, duration)
        let start = min(max(0, trimStart), max(0, d - 0.1))
        var end = trimEnd ?? d
        end = min(max(end, start + 0.1), d)
        return (start, max(0.0, end - start))
    }

    /// Background time for output time t: start + (t mod length). If the background is longer than needed it simply plays.
    public static func sourceTime(outputTime t: Double, duration: Double, trimStart: Double = 0, trimEnd: Double? = nil) -> Double {
        let w = window(duration: duration, trimStart: trimStart, trimEnd: trimEnd)
        guard w.length > 0.0001 else { return w.start }
        let tt = max(0, t)
        var m = tt.truncatingRemainder(dividingBy: w.length)
        if m < 0 { m += w.length }
        return w.start + m
    }

    /// Which loop pass (0 = first) output time t is in. A new pass means the reader must restart from the trim start.
    public static func loopIndex(outputTime t: Double, duration: Double, trimStart: Double = 0, trimEnd: Double? = nil) -> Int {
        let w = window(duration: duration, trimStart: trimStart, trimEnd: trimEnd)
        guard w.length > 0.0001 else { return 0 }
        return Int((max(0, t) / w.length).rounded(.down))
    }

    /// How many times the background repeats over an output of the given length.
    public static func loopsNeeded(outputDuration: Double, duration: Double, trimStart: Double = 0, trimEnd: Double? = nil) -> Int {
        let w = window(duration: duration, trimStart: trimStart, trimEnd: trimEnd)
        guard w.length > 0.0001, outputDuration > 0 else { return 1 }
        return Int((outputDuration / w.length).rounded(.up))
    }
}
